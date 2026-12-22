# frozen_string_literal: true

module FastRspec
  module Isolation
    # Workers get a logical Redis database each, 1 to 15, whatever database the app asked for:
    # 0, where a developer's own data tends to live, is never touched by a worker. The workers
    # beyond that, and threads, which may share one client, get a key prefix instead.
    module Redis
      autoload :KeyPositions, 'fast_rspec/isolation/redis/key_positions'
      autoload :Middleware,   'fast_rspec/isolation/redis/middleware'
      autoload :Namespace,    'fast_rspec/isolation/redis/namespace'

      # Redis ships with 16 databases. Wrapping around would let two workers share one.
      DATABASES = 15
      URL = %r{\Arediss?://}
      @lock = Mutex.new

      class << self
        def applies?
          Isolation.enabled?(:redis) && (client? || urls.any?) && !configured_by_user?
        end

        def configured_by_user? = ParallelizeSetup.mentions?(/redis/i)

        def prepare
          @database = nil
          @namespaces = {}.freeze
          return unless client? || load_client
          # A cluster has no logical databases, and its client resolves keys to nodes by itself.
          return Isolation.debug('Redis Cluster is shared by all workers') if defined?(::RedisClient::Cluster)

          Middleware.install
        end

        def boot(id)
          return use_namespace(id) if Isolation.threads? || id >= DATABASES

          @database = id + 1
          # For subprocesses, and for clients not built on redis-client.
          urls.each { |name, url| ENV[name] = with_database(url, @database) }
        end

        def release(id)
          namespace = @namespaces[id]
          return unless namespace

          @lock.synchronize { @namespaces = @namespaces.except(id).freeze }
          namespace.clear
        end

        # The logical database every connection of this process must use, if it has one.
        attr_reader :database

        # The current worker's namespace, if its keys need one.
        def namespace = @namespaces && @namespaces[Runner.worker_id]

        private

        def client? = defined?(::RedisClient) ? true : false

        # A worker that loads the client itself, after the fork, would find no middleware to
        # keep its FLUSHALL in its own database.
        def load_client
          return false if urls.empty?

          require 'redis_client'
          true
        rescue LoadError
          false
        end

        def use_namespace(id)
          @lock.synchronize { @namespaces = @namespaces.merge(id => Namespace.new("fast_rspec:w#{id}:")).freeze }
        end

        def urls = ENV.select { |_name, value| value.match?(URL) }

        def with_database(url, database)
          require 'uri'
          uri = URI.parse(url)
          uri.path = "/#{database}"
          uri.to_s
        end
      end
    end
  end
end
