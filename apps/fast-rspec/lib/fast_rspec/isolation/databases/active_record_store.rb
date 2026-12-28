# frozen_string_literal: true

module FastRspec
  module Isolation
    module Databases
      # Points Active Record at the worker's databases.
      class ActiveRecordStore
        # Runs statements on connections of its own, outside the app's pools.
        class Connector
          Session = Struct.new(:connection) do
            def execute(sql) = connection.execute(sql)
            def rows(sql) = connection.select_rows(sql)
            def quote(value) = connection.quote(value)
            def quote_name(name) = connection.quote_column_name(name)
          end

          def initialize(config, pool)
            @config = config
            @pool = pool
          end

          def session(database, &)
            handler = ::ActiveRecord::ConnectionAdapters::ConnectionHandler.new
            pool = handler.establish_connection(renamed(database), owner_name: 'FastRspec',
                                                                   role: :writing, shard: :default)
            pool.with_connection { |connection| yield Session.new(connection) }
          ensure
            pool&.disconnect!
          end

          # At the address that a URL has. It may leave the rest to the configuration, as with Rails.
          def at(url, &)
            rest = @config.configuration_hash.except(:host, :port, :socket)
            config = ::ActiveRecord::DatabaseConfigurations::UrlConfig.new(@config.env_name, @config.name, url, rest)
            self.class.new(config, nil).session(config.database, &)
          end

          # The app's own open connection: the only one that sees an in-memory database. Another
          # thread may have leased it, but only runner threads are awake while this runs.
          def current(&)
            connection = @pool&.connections&.first
            connection ? yield(Session.new(connection)) : session(@config.database, &)
          end

          # Into a new database, which the block gets to see before. False when the app keeps no schema file.
          def load_schema(database)
            tasks = ::ActiveRecord::Tasks::DatabaseTasks
            config = renamed(database)
            file = schema_file(tasks, config)
            return false unless file && File.exist?(file)

            # Before Rails 8.0 all databases have files of one format.
            format = config.respond_to?(:schema_format) ? config.schema_format : ::ActiveRecord.schema_format
            keeping_base_connection do
              quietly do
                tasks.create(config)
                yield if block_given?
                tasks.with_temporary_connection(config, clobber: true) { tasks.load_schema(config, format, file) }
              end
            end
            true
          end

          private

          # Outside Rails the tasks know no db directory unless they are told.
          def schema_file(tasks, config)
            tasks.schema_dump_path(config) if defined?(::Rails.application) || tasks.instance_variable_get(:@db_dir)
          end

          # The database tasks work by pointing ActiveRecord::Base at the database in question.
          def keeping_base_connection
            previous = base_config
            yield
          ensure
            base = ::ActiveRecord::Base
            previous ? base.establish_connection(previous) : base.remove_connection
          end

          def base_config
            ::ActiveRecord::Base.connection_db_config
          rescue ::ActiveRecord::ConnectionNotEstablished
            nil
          end

          # They also announce themselves on $stdout.
          def quietly
            previous = ENV.fetch('VERBOSE', nil)
            ENV['VERBOSE'] = 'false'
            yield
          ensure
            ENV['VERBOSE'] = previous
          end

          def renamed(database) = ActiveRecordStore.renamed(@config, database)
        end

        # Rails' own per-worker setup, which the frontend runs with the user's hooks, would
        # append a second suffix and load the schema again.
        module TestDatabasesGuard
          def create_and_load_schema(*, **) = Databases.active? ? nil : super
        end

        # Private databases in memory share a name but not their contents.
        def self.key(config)
          hash = config.configuration_hash
          key = [config.adapter, hash[:host], hash[:port]&.to_i, hash[:socket], config.database]
          own_memory?(config) ? key << config.object_id : key
        end

        def self.own_memory?(config)
          Databases.engine_for(config.adapter) == SQLite && SQLite.private?(config.database)
        end

        # URL configurations take the database from the hash too, so a plain one will do.
        def self.renamed(config, database)
          hash = config.configuration_hash.except(:url).merge(database: database)
          # Settings that make sense for the app's database only.
          ::ActiveRecord::DatabaseConfigurations::HashConfig.new(config.env_name, config.name, hash)
        end

        def rows?
          isolated.uniq { |config| self.class.key(config) }.any? do |config|
            connector = Connector.new(config, pool_of(config))
            Databases.engine_for(config.adapter).new(connector, config.database).rows?
          rescue ::ActiveRecord::ActiveRecordError
            false # none that a test could see
          end
        end

        def prepare(clones)
          WorkerHandler.reset
          @clones = clones
          # Rails appends the worker's number to what database.yml says without a TEST_ENV_NUMBER.
          @names = UserNames.new(env) unless schema_only?
          mention_somebody_elses
          @configs = isolated.each { |config| register(config) }
          @configs.select! { |config| clones.known?(self.class.key(config)) }
          Newcomers.prepare((pools.map(&:db_config) + named).map { |config| self.class.key(config) }.uniq, clones)
          guard_rails_setup
          load_for_workers
        end

        def disconnect
          pools.each do |pool|
            next SQLite.expect_inherited_connections if memory?(pool.db_config)

            # They stay in the pool, as they open by themselves if somebody has kept one, and then have to be closed
            # again. `disconnect!` of the pool would take them out, and wait for the main thread to return its own,
            # which is blocked until the run ends if workers are threads.
            pool.connections.each do |connection|
              # The reaper of Active Record 8.1 connects idle ones again.
              connection.allow_preconnect = false if connection.respond_to?(:allow_preconnect=)
              connection.disconnect!
            end
          end
        end

        # A connection of no pool, which somebody has made by hand, would keep PostgreSQL from copying the database. It
        # opens again by itself when it is used. One to another database stays, as it may hold a lock for the whole run.
        # JRuby can list classes, but no other objects.
        def disconnect_loose
          return if RUBY_ENGINE == 'jruby'

          copied = @configs.select { |config| Databases.engine_for(config.adapter) == Postgresql }.map(&:database)
          return if copied.empty? || !defined?(::ActiveRecord::ConnectionAdapters::PostgreSQLAdapter)

          ObjectSpace.each_object(::ActiveRecord::ConnectionAdapters::PostgreSQLAdapter) do |adapter|
            next unless adapter.pool.is_a?(::ActiveRecord::ConnectionAdapters::NullPool) && adapter.active?

            adapter.disconnect! if copied.include?(adapter.current_database)
          end
        end

        def boot(id)
          names = @clones.names(id)
          signatures = @clones.signatures(id)
          Remade.install(signatures)
          Newcomers.install(names.values + signatures.map { |_engine, _server, name, _label| name })
          KeptConnections.install(@clones)
          lead_models(names, id)
          return WorkerHandler.install(id, names) if Isolation.threads?

          # Pools hold on to these very objects and were emptied by the fork: they reconnect
          # to whatever the configuration says now.
          @configs.each { |config| config._database = names.fetch(self.class.key(config)) }
        end

        # Those of these changes to the environment with which programs that a test starts find the same databases.
        def agree(changes, id)
          mine = @configs.select { |config| named.include?(config) }.to_h { |config| [config.name, config.database] }
          (@names || UserNames.new(env)).agree(changes, id, mine)
        end

        def release(id)
          Isolation.threads? ? WorkerHandler.uninstall(id) : disconnect_all
        end

        private

        # Or each of them would do it.
        def load_for_workers = [Adapters, KeptConnections, Mysql, Remade]

        def env = ::ActiveRecord::ConnectionHandling::DEFAULT_ENV.call

        def pool_of(config)
          key = self.class.key(config)
          pools.find { |pool| self.class.key(pool.db_config) == key }
        end

        def pools = ::ActiveRecord::Base.connection_handler.connection_pool_list(:all)

        def disconnect_all = pools.each(&:disconnect!)

        def named = ::ActiveRecord::Base.configurations.configs_for(env_name: env, include_hidden: true)

        # Named configurations and those only ever passed to establish_connection. `database_tasks:
        # false` marks a database the app merely reads; a replica is the same database as its
        # primary, but its user may not be allowed to clone it, so it comes second.
        def isolated
          # Without a connection there is nothing in memory yet.
          kept = named.reject { |config| self.class.own_memory?(config) }
          configs = (pools.map(&:db_config) + kept).uniq(&:object_id).reject { |config| somebody_elses?(config) }
          owned = configs.select(&:database_tasks?).map { |config| self.class.key(config) }
          configs.select { |config| owned.include?(self.class.key(config)) && Databases.engine_for(config.adapter) }
                 .partition(&:database_tasks?).flatten
        end

        # A database on a server that a model was connected to by hand, though the test environment has
        # databases of its own: reference data, or another app's. It may be big, and it may be in use,
        # so it is not cloned unless it calls itself a test database.
        def somebody_elses?(config)
          return false if named.empty? || [nil, SQLite].include?(Databases.engine_for(config.adapter))

          test = /test/i
          named.none? { |known| self.class.key(known) == self.class.key(config) } &&
            !config.database.to_s.match?(test) && (config.env_name == env || !config.env_name.match?(test))
        end

        def mention_somebody_elses
          names = pools.map(&:db_config).select { |config| somebody_elses?(config) }.map(&:database).uniq
          return if names.empty?

          warn("fast_rspec: workers share #{names.join(', ')}, which a model connects to and the test " \
               'environment in database.yml does not name.')
        end

        # On a machine that never ran the suite there may be nothing to clone yet.
        def register(config, created: false)
          connector = Connector.new(config, pool_of(config))
          created ||= connector.load_schema(config.database) if missing_file?(config)
          @clones.register(self.class.key(config), connector, config.database.to_s, rows: !schema_only?) do |id|
            user_name(config, id)
          end
        rescue ::ActiveRecord::NoDatabaseError
          return register(config, created: true) if !created && connector.load_schema(config.database)

          Isolation.debug("#{config.database} does not exist and has no schema file to create it from")
        rescue ::ActiveRecord::ConnectionNotEstablished => e
          Databases.report_unreachable(config.database || 'the default database', e)
        end

        # What Rails would do is in a file that is loaded for its own tests.
        def schema_only? = Databases.schema_only && !::ActiveRecord.autoload?(:TestDatabases)

        def missing_file?(config)
          sqlite?(config) && !memory?(config) && !File.exist?(SQLite.path(config.database))
        end

        # A connection made by hand is called `primary` as well.
        def user_name(config, id)
          by_name = ->(known) { known.name == config.name && known.database == config.database }
          @names[config.name, id] if @names && named.any?(&by_name)
        end

        # `table_name = "#{AuditRecord.connection_db_config.database}.logs"` is the usual way to join tables
        # of two databases in MySQL. A model that was loaded before the workers has the template's name.
        def lead_models(names, id)
          return if names.none? { |key, _name| Databases.engine_for(key.first) == Mysql }

          ::ActiveRecord::Base.descendants.reject(&:abstract_class?).each do |model|
            database, table = model.table_name.to_s.delete('`').split('.', 2)
            config = model.connection_db_config if table
            next unless config && Databases.engine_for(config.adapter) == Mysql # others have schemas there

            clone = @clones.neighbour(self.class.key(config), database, id) { mysql_server(config) }
            lead_model(model, database, "#{clone}.#{table}") if clone && clone != database
          end
        end

        # Once for all models that use it.
        def mysql_server(config)
          (@servers ||= {}).fetch(self.class.key(config)) do |key|
            @servers[key] = Connector.new(config, nil).session(config.database) { |session| Mysql.server_id(session) }
          rescue ::ActiveRecord::ActiveRecordError => e
            @servers[key] = Databases.report_unreachable(config.database, e)
          end
        end

        def lead_model(model, database, table_name)
          raise Error, <<~MESSAGE if Isolation.threads?
            #{model}.table_name is #{model.table_name}, and every worker has a #{database} of its own. Worker threads
            share the model: leave the database out, or set FAST_RSPEC_WORKERS=1.
          MESSAGE

          model.table_name = table_name
        end

        def guard_rails_setup
          return if ::ActiveRecord.autoload?(:TestDatabases) # not loaded, so not hooked in either

          ::ActiveRecord::TestDatabases.singleton_class.prepend(TestDatabasesGuard)
        end

        def sqlite?(config) = Databases.engine_for(config.adapter) == SQLite

        def memory?(config) = sqlite?(config) && SQLite.memory?(config.database)
      end
    end
  end
end
