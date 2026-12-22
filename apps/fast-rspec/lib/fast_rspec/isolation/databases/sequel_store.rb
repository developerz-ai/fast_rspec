# frozen_string_literal: true

module FastRspec
  module Isolation
    module Databases
      # Points every Sequel::Database at the worker's copy.
      class SequelStore
        class Connector
          Session = Struct.new(:database) do
            def execute(sql) = database.run(sql)
            def rows(sql) = database.fetch(sql).map(&:values)
            def quote(value) = database.literal(value)
            def quote_name(name) = database.literal(::Sequel.identifier(name))
          end

          def initialize(database)
            @database = database
          end

          def session(name)
            options = @database.opts.except(:uri, :orig_opts).merge(database: name, keep_reference: false)
            ::Sequel.connect(options) { |database| yield Session.new(database) }
          end

          def current = yield(Session.new(@database))

          # Sequel knows of no schema file.
          def load_schema(_database) = false
        end

        # In-memory databases share a name but not their contents.
        def self.key(database)
          options = database.opts
          key = [database.adapter_scheme.to_s, *options.values_at(:host, :port, :socket), options[:database].to_s]
          memory?(database) ? key << database.object_id : key
        end

        def self.memory?(database) = database.database_type == :sqlite && SQLite.memory?(database.opts[:database])

        def prepare(clones)
          @clones = clones
          @databases = ::Sequel::DATABASES.select do |database|
            key = self.class.key(database)
            clones.register(key, Connector.new(database), database.opts[:database].to_s)
            clones.known?(key)
          rescue ::Sequel::DatabaseConnectionError => e
            Databases.report_unreachable(database.opts[:database], e)
          end
        end

        def disconnect
          in_memory, others = ::Sequel::DATABASES.partition { |database| self.class.memory?(database) }
          others.each(&:disconnect)
          SQLite.expect_inherited_connections if in_memory.any?
        end

        # Sequel's options were evaluated by the suite's own code; there is no file to ask again.
        def create_user_named = nil

        # A Sequel::Database is one pool that threads share. Each thread has its own connection,
        # so transactions still isolate; truncation does not.
        def boot(id)
          if Isolation.threads?
            Isolation.debug('Sequel databases are shared by worker threads') if @databases.any?
            return
          end

          @databases.to_h do |database|
            key = self.class.key(database)
            name = @clones.provision(key, id)
            database.disconnect
            database.opts[:database] = name
            [key, name]
          end
        end

        def release(_id)
          @databases.each(&:disconnect) unless Isolation.threads?
        end
      end
    end
  end
end
