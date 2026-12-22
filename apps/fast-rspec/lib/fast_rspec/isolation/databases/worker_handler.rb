# frozen_string_literal: true

module FastRspec
  module Isolation
    module Databases
      # Threads share Active Record's one connection handler, and with it every pool. Under the
      # thread pool each worker gets a handler of its own whose pools lead to its own databases.
      module WorkerHandler
        # Looked up by worker rather than per thread, so that any thread that enters a worker
        # (the runner's own wind-down, a Capybara server) reaches that worker's databases.
        module Lookup
          def connection_handler = WorkerHandler.current || WorkerHandler.refuse_finished || super
        end

        # What an establish_connection asked for, before the worker's database was put in.
        Request = Struct.new(:config, :owner, :role, :shard)

        @handlers = {}.freeze
        @requests = {}.freeze
        @lock = Mutex.new

        class << self
          # For a new run in the same process.
          def reset = @lock.synchronize { @handlers = {}.freeze }

          def install(id, names)
            shared_pools = ::ActiveRecord::Base.connection_handler.connection_pool_list(:all)
            handler = handler_class.new(names)
            shared_pools.each do |pool|
              handler.establish_connection(pool.db_config, owner_name: owner(pool), role: pool.role, shard: pool.shard)
            end
            base = ::ActiveRecord::Base.singleton_class
            base.prepend(Lookup) unless base.include?(Lookup)
            @lock.synchronize { @handlers = @handlers.merge(id => handler).freeze }
          end

          def uninstall(id)
            handler = @handlers[id]
            @lock.synchronize { @handlers = @handlers.merge(id => nil).freeze }
            handler&.clear_all_connections!(:all)
          end

          def current = @handlers[Runner.worker_id]

          # The next handler would be the app's own, and its database the one that the clones are made of.
          def refuse_finished
            return unless @handlers.key?(id = Runner.worker_id)

            raise Error, "worker #{id} has finished, and with it its databases, but something that a test has " \
                         'started still uses Active Record: a job, or a thread. Let the test wait for it.'
          end

          def remember(pool, config)
            owner = owner(pool)
            request = Request.new(config, owner, pool.role, pool.shard)
            key = [owner.primary_class? ? 'ActiveRecord::Base' : owner.name, pool.role, pool.shard]
            @lock.synchronize { @requests = @requests.merge(key => request).freeze }
          end

          # A model loaded by one worker establishes its connection there only, yet the class
          # is there for all of them.
          def recall(name, role, shard) = @requests[[name, role, shard]]

          private

          # Renamed in Rails 8.0.
          def owner(pool)
            config = pool.pool_config
            config.respond_to?(:connection_descriptor) ? config.connection_descriptor : config.connection_class
          end

          # Defined on first use: Active Record is not loaded when this file is.
          def handler_class
            @handler_class ||= Class.new(::ActiveRecord::ConnectionAdapters::ConnectionHandler) { include Isolated }
          end
        end

        module Isolated
          # `names` maps ActiveRecordStore.key of a template to the worker's database.
          def initialize(names)
            super()
            @names = names
          end

          def establish_connection(config, **)
            config = ::ActiveRecord::Base.configurations.resolve(config)
            name = @names[ActiveRecordStore.key(config)]
            pool = super(name ? ActiveRecordStore.renamed(config, name) : config, **)
            WorkerHandler.remember(pool, config)
            pool
          end

          def retrieve_connection_pool(name, role: ::ActiveRecord::Base.current_role,
                                       shard: ::ActiveRecord::Base.current_shard, **)
            known = get_pool_manager(name)&.get_pool_config(role, shard)
            request = known ? nil : WorkerHandler.recall(name, role, shard)
            return super unless request

            establish_connection(request.config, owner_name: request.owner, role: role, shard: shard)
          end
        end
      end
    end
  end
end
