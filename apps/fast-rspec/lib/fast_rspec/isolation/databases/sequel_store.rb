# frozen_string_literal: true

module FastRspec
  module Isolation
    module Databases
      # Points every Sequel::Database at the worker's copies, one with shards at one for each.
      class SequelStore
        class Connector
          Session = Struct.new(:database) do
            def execute(sql) = database.run(sql)

            # Sequel makes a hash of a row, so of two columns with the same name, or without one, the first is lost.
            def rows(sql)
              dataset = database.fetch(sql)
              rows = dataset.map(&:values)
              columns = dataset.columns
              raise ArgumentError, "columns without a name of their own: #{sql}" if columns.uniq.size < columns.size

              rows
            end

            def quote(value) = database.literal(value)
            def quote_name(name) = database.literal(::Sequel.identifier(name))
          end

          # `options` are those of one of the database's servers.
          def initialize(database, options)
            @database = database
            @options = options
          end

          def session(name)
            options = @options.except(:uri, :orig_opts).merge(database: name, keep_reference: false)
            ::Sequel.connect(options) { |database| yield Session.new(database) }
          end

          # At the address that a URL has.
          def at(url)
            ::Sequel.connect(url, keep_reference: false) { |database| yield Session.new(database) }
          end

          # Only the database's own connection sees what is in memory.
          def current(&)
            SequelStore.memory?(@database) ? yield(Session.new(@database)) : session(@options[:database], &)
          end

          # Sequel knows of no schema file.
          def load_schema(_database) = false
        end

        # Every connection is made with these. In a worker they lead to its own databases, whatever they
        # were put together from: shards may be given by a block, and the options be frozen.
        module Lead
          class << self
            attr_accessor :names
          end

          private

          def server_opts(...)
            options = super
            name = Lead.names[SequelStore.key(self, options)]
            name ? options.merge(database: name) : options
          end
        end

        # Private databases in memory share a name but not their contents.
        def self.key(database, options)
          key = [database.adapter_scheme.to_s, *options.values_at(:host, :port, :socket), options[:database].to_s]
          key[2] = key[2]&.to_i
          memory?(database, options) && SQLite.private?(options[:database]) ? key << database.object_id : key
        end

        def self.memory?(database, options = database.opts)
          database.database_type == :sqlite && SQLite.memory?(options[:database])
        end

        # A Sequel::Database is one pool that threads share. Each thread has its own connection,
        # so transactions still isolate; truncation does not.
        def prepare(clones)
          @clones = clones
          @databases = own
          if FastRspec.configuration.pool == :fork
            @databases.each { |database| register(database) }
          elsif @databases.any?
            Isolation.debug('Sequel databases are shared by worker threads')
          end
        end

        def disconnect
          in_memory, others = own.partition { |database| self.class.memory?(database) }
          others.each(&:disconnect)
          SQLite.expect_inherited_connections if in_memory.any?
        end

        def boot(id)
          return if Isolation.threads?

          Lead.names = @clones.names(id)
          ::Sequel::Database.prepend(Lead)
          @databases.each do |database|
            name = Lead.names[self.class.key(database, database.opts)]
            database.disconnect
            # For those who ask. With shards, what these do not say themselves is taken from here.
            database.opts[:database] = name if name && database.servers.one? && !database.opts.frozen?
          end
        end

        def release(_id)
          @databases.each(&:disconnect) unless Isolation.threads?
        end

        private

        # Without those that borrow Active Record's connection, which is taken care of there.
        def own
          ::Sequel::DATABASES.reject do |database|
            defined?(::Sequel::ActiveRecordConnection) && database.is_a?(::Sequel::ActiveRecordConnection)
          end
        end

        def register(database)
          database.servers.each do |server|
            options = database.send(:server_opts, server)
            name = options[:database].to_s
            @clones.register(self.class.key(database, options), Connector.new(database, options), name)
          rescue ::Sequel::DatabaseConnectionError => e
            Databases.report_unreachable(name, e)
          end
        end
      end
    end
  end
end
