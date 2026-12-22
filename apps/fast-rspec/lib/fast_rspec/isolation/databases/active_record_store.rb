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

          # The app's own open connection: the only one that sees an in-memory database. Another
          # thread may have leased it, but only runner threads are awake while this runs.
          def current(&)
            connection = @pool&.connections&.first
            connection ? yield(Session.new(connection)) : session(@config.database, &)
          end

          # False when the app keeps no schema file to load.
          def load_schema(database)
            tasks = ::ActiveRecord::Tasks::DatabaseTasks
            config = renamed(database)
            file = schema_file(tasks, config)
            return false unless file && File.exist?(file)

            # Creates the database if need be. Rails 8.0 dropped the format argument.
            takes_format = tasks.method(:reconstruct_from_schema).parameters.size > 2
            arguments = takes_format ? [::ActiveRecord.schema_format, file] : [file]
            keeping_base_connection { quietly { tasks.reconstruct_from_schema(config, *arguments) } }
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

        def self.key(config)
          hash = config.configuration_hash
          [config.adapter, hash[:host], hash[:port]&.to_i, hash[:socket], config.database]
        end

        # URL configurations take the database from the hash too, so a plain one will do.
        def self.renamed(config, database)
          hash = config.configuration_hash.except(:url).merge(database: database)
          # Settings that make sense for the app's database only.
          ::ActiveRecord::DatabaseConfigurations::HashConfig.new(config.env_name, config.name, hash)
        end

        def rows?
          isolated(configs(env)).uniq { |config| self.class.key(config) }.any? do |config|
            connector = Connector.new(config, pool_of(config))
            Databases.engine_for(config.adapter).new(connector, config.database).rows?
          rescue ::ActiveRecord::ActiveRecordError
            false # none that a test could see
          end
        end

        def prepare(clones)
          @clones = clones
          # Rails appends the worker's number to what database.yml says without a TEST_ENV_NUMBER.
          @names = UserNames.new(env) unless schema_only?
          @configs = isolated(configs(env)).each { |config| register(config) }
          @configs.select! { |config| clones.known?(self.class.key(config)) }
          guard_rails_setup
        end

        def disconnect
          pools.each do |pool|
            next SQLite.expect_inherited_connections if memory?(pool.db_config)

            # A pool would wait for the main thread, blocked until the run ends, to return its
            # connection. Active Record reopens closed ones by itself.
            Isolation.threads? ? pool.connections.each(&:disconnect!) : pool.disconnect!
          end
        end

        # In the parent, because the first worker's database may be the template itself, which
        # cannot be copied once that worker is connected to it.
        def create_user_named
          FastRspec.configuration.workers.times do |id|
            @configs.each do |config|
              name = user_name(config, id)
              @clones.ensure_named(self.class.key(config), name) if name
            end
          end
        end

        # In a fork it returns the worker's names by key.
        def boot(id)
          return WorkerHandler.install(id, database_names(id)) if Isolation.threads?

          # Pools hold on to these very objects and were emptied by the fork: they reconnect
          # to whatever the configuration says now.
          names = database_names(id)
          @configs.each { |config| config._database = names.fetch(self.class.key(config)) }
          names
        end

        def release(id)
          Isolation.threads? ? WorkerHandler.uninstall(id) : disconnect_all
        end

        private

        def env = ::ActiveRecord::ConnectionHandling::DEFAULT_ENV.call

        def pool_of(config)
          key = self.class.key(config)
          pools.find { |pool| self.class.key(pool.db_config) == key }
        end

        def pools = ::ActiveRecord::Base.connection_handler.connection_pool_list(:all)

        def disconnect_all = pools.each(&:disconnect!)

        # Named configurations and those only ever passed to establish_connection.
        def configs(env)
          named = ::ActiveRecord::Base.configurations.configs_for(env_name: env, include_hidden: true)
          (pools.map(&:db_config) + named).uniq(&:object_id)
        end

        # `database_tasks: false` marks a database the app merely reads; a replica is the same
        # database as its primary.
        def isolated(configs)
          owned = configs.select(&:database_tasks?).map { |config| self.class.key(config) }
          configs.select { |config| owned.include?(self.class.key(config)) && Databases.engine_for(config.adapter) }
        end

        def register(config)
          key = self.class.key(config)
          return if @clones.known?(key)

          connector = Connector.new(config, pool_of(config))
          # On a machine that never ran the suite there may be nothing to clone yet.
          if exists?(config, connector) || connector.load_schema(config.database) || sqlite?(config)
            @clones.register(key, connector, config.database, rows: !schema_only?)
          else
            Isolation.debug("#{config.database} does not exist and has no schema file to create it from")
          end
        rescue ::ActiveRecord::ConnectionNotEstablished => e
          Databases.report_unreachable(config.database, e)
        end

        # What Rails would do is in a file that is loaded for its own tests.
        def schema_only? = Databases.schema_only && !::ActiveRecord.autoload?(:TestDatabases)

        def exists?(config, connector)
          return memory?(config) || File.exist?(SQLite.path(config.database)) if sqlite?(config)

          connector.session(config.database) { |session| session.rows('SELECT 1') }
          true
        rescue ::ActiveRecord::NoDatabaseError
          false
        end

        # A name the user gave any configuration of a database wins over a clone of ours.
        def database_names(id)
          @configs.group_by { |config| self.class.key(config) }.to_h do |key, configs|
            [key, configs.filter_map { |config| user_name(config, id) }.first || @clones.provision(key, id)]
          end
        end

        def user_name(config, id) = @names && @names[config.name, id]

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
