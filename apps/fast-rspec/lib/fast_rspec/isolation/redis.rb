# frozen_string_literal: true

module FastRspec
  module Isolation
    # Every worker has databases of its own on every Redis server it connects to, however many of
    # them the app uses. Clients go on naming the app's databases, `db: 5` say; which part of the
    # server that is for this worker is decided underneath them, as described in Share.
    #
    # Shared by all workers, for want of anything to divide: pub/sub channels, but for Action
    # Cable's, and a Redis Cluster.
    module Redis
      autoload :Claims,       'fast_rspec/isolation/redis/claims'
      autoload :KeyPositions, 'fast_rspec/isolation/redis/key_positions'
      autoload :LegacyClient, 'fast_rspec/isolation/redis/legacy_client'
      autoload :Link,         'fast_rspec/isolation/redis/link'
      autoload :Middleware,   'fast_rspec/isolation/redis/middleware'
      autoload :Namespace,    'fast_rspec/isolation/redis/namespace'
      autoload :Servers,      'fast_rspec/isolation/redis/servers'
      autoload :Session,      'fast_rspec/isolation/redis/session'
      autoload :Share,        'fast_rspec/isolation/redis/share'
      autoload :Urls,         'fast_rspec/isolation/redis/urls'

      # Signs that a parallelize_setup block gives the worker its own part of Redis, and does not
      # merely empty what there is. Kredis' railtie registers a block by itself: it names Kredis'
      # keys, and no other client's.
      USER_SETUP = /(?<!k)redis.*(?:\bnew\b|\bselect\b|namespace|(?<![=!<>])=(?![=~]))|
                    (?<![=!<>])=(?![=~]).*(?<!k)redis/ix

      GEMS = { 'redis-client' => 'redis_client', 'redis' => 'redis' }.freeze
      @lock = Mutex.new

      class << self
        def applies?
          Isolation.enabled?(:redis) && (clients.any? || GEMS.keys.any? { |name| Detect.gem?(name) } || Urls.any?) &&
            !configured_by_user?
        end

        def configured_by_user? = ParallelizeSetup.mentions?(USER_SETUP)

        def prepare
          @servers = {}.freeze
          load_clients
          clients.each(&:install)
          @urls = Urls.new(clients)
          return unless defined?(::RedisClient::Cluster)

          warn('fast_rspec: all workers share the Redis Cluster, which has no databases to give them. Put ' \
               "ENV['TEST_ENV_NUMBER'] into the names of its keys, or run with FAST_RSPEC_WORKERS=1.")
        end

        def boot(id)
          servers = Servers.new(@urls)
          @lock.synchronize { @servers = @servers.merge(id => servers).freeze }
          return if Isolation.threads?

          @urls.move_to(servers)
          separate_action_cable(id)
        end

        def release(id)
          servers = @servers[id]
          # A forked worker keeps them for whatever it does on its way out.
          @lock.synchronize { @servers = @servers.except(id).freeze } if Isolation.threads?
          servers&.release
        end

        # The current worker's part of a server; nil outside of workers and where there are no
        # parts. The block opens a Link to the server when there is none yet.
        def share(server, &) = @servers && @servers[Runner.worker_id]&.share(server, &)

        # The app's database behind a number or a URL that was moved, see Urls; nil for any other.
        def meant(database) = @urls&.meant(database)

        def command_errors = @command_errors ||= errors_named(:CommandError)

        def errors = @errors ||= errors_named(:Error, :BaseError)

        private

        # The ways to reach Redis: redis-client, which the redis gem since 5, Sidekiq and others
        # are built on, and the client of the redis gem before.
        def clients
          found = []
          found << Middleware if defined?(::RedisClient)
          found << LegacyClient if defined?(::Redis::Client) && !(found.any? && ::Redis::Client < ::RedisClient)
          found
        end

        # A client that a worker loads by itself would know nothing of us.
        def load_clients
          wanted = GEMS.keys.select { |name| Detect.gem?(name) }
          wanted = GEMS.keys if wanted.empty? && clients.empty?
          wanted.each do |name|
            require GEMS.fetch(name)
          rescue LoadError
            nil # not installed, so nothing here uses it
          end
        end

        def errors_named(*names)
          [(::RedisClient if defined?(::RedisClient)), (::Redis if defined?(::Redis))].compact.flat_map do |client|
            names.select { |name| client.const_defined?(name, false) }.map { |name| client.const_get(name) }
          end
        end

        # Channels belong to no database. Action Cable can be told to use others; it asks for the
        # prefix with every message.
        def separate_action_cable(id)
          return unless defined?(::ActiveSupport)

          worker = "fast_rspec:#{Process.pid}:w#{id}"
          ::ActiveSupport.on_load(:action_cable) do
            next unless cable && cable.fetch('adapter', 'redis') == 'redis'

            prefix = [cable[:channel_prefix], worker].compact.join(':')
            self.cable = cable.merge(channel_prefix: prefix)
          end
        end
      end
    end
  end
end
