# frozen_string_literal: true

module FastRspec
  module Isolation
    # Every worker has a part of its own in each Redis database that the app uses: its keys carry a
    # prefix, which commands get underneath the app's clients and replies lose again.
    #
    # Why not a database per worker: nothing tells for certain that a database is nobody else's, and
    # tests like to empty theirs. A key with our prefix is ours, and we delete no other.
    #
    # Shared by all workers: pub/sub channels, but for Action Cable's, and a Redis Cluster, where
    # the name of a key decides which server has it.
    module Redis
      autoload :KeyPositions, 'fast_rspec/isolation/redis/key_positions'
      autoload :LegacyClient, 'fast_rspec/isolation/redis/legacy_client'
      autoload :Link,         'fast_rspec/isolation/redis/link'
      autoload :Middleware,   'fast_rspec/isolation/redis/middleware'
      autoload :Namespace,    'fast_rspec/isolation/redis/namespace'
      autoload :Ractors,      'fast_rspec/isolation/redis/ractors'
      autoload :Scripts,      'fast_rspec/isolation/redis/scripts'
      autoload :Session,      'fast_rspec/isolation/redis/session'
      autoload :Worker,       'fast_rspec/isolation/redis/worker'

      # What a Ractor gets that asks for something of the process. JRuby and TruffleRuby have none.
      OUT_OF_REACH = (defined?(::Ractor) ? [::Ractor::IsolationError] : []).freeze

      # Signs that a parallelize_setup block gives the worker its own part of Redis, and does not
      # merely empty what there is. Kredis' railtie registers a block by itself: it names Kredis'
      # keys, and no other client's.
      USER_SETUP = /(?<!k)redis.*(?:\bnew\b|\bselect\b|namespace|(?<![=!<>])=(?![=~]))|
                    (?<![=!<>])=(?![=~]).*(?<!k)redis/ix

      GEMS = { 'redis-client' => 'redis_client', 'redis' => 'redis' }.freeze

      # What a worker may have to tell the user.
      TOPICS = %i[shared indexes flushed left channels].freeze
      @lock = Mutex.new

      class << self
        def applies? = Isolation.enabled?(:redis) && in_use? && !configured_by_user?

        def configured_by_user? = ParallelizeSetup.mentions?(USER_SETUP)

        # Of the gems. A project may have a class of its own by such a name.
        def client_classes
          [(::RedisClient if defined?(::RedisClient::BasicMiddleware)),
           (::Redis::Client if defined?(::Redis::VERSION) && defined?(::Redis::Client))].compact
        end

        def prepare
          @workers = {}.freeze
          @turns = TOPICS.to_h { |topic| [topic, turn] }
          @belongings = Belongings.new('its keys stay in Redis until a run on another day deletes them')
          load_clients
          clients.each(&:install)
          # Once for all workers. A Ractor can read what is there, but add nothing, nor load anything before Ruby 4.0.
          constants.each { |name| const_get(name) }
          errors && command_errors
          return unless defined?(::RedisClient::Cluster)

          warn('fast_rspec: all workers share the Redis Cluster, whose keys cannot be renamed. Put ' \
               "ENV['TEST_ENV_NUMBER'] into their names, or run with FAST_RSPEC_WORKERS=1.")
        end

        def boot(id)
          worker = Worker.new
          @lock.synchronize { @workers = @workers.merge(id => worker).freeze }
          return mention_shared_channels if Isolation.threads?

          Ractors.prepare(worker)
          Isolation.after_exit_handlers { worker.clear }
          separate_action_cable(worker)
        end

        # A forked worker is not done yet: exit handlers of the tests may still write.
        def release(id)
          return unless Isolation.threads?

          worker = @workers[id]
          @lock.synchronize { @workers = @workers.except(id).freeze }
          worker&.clear
        end

        # In the parent, for a worker that is dead and could not do it. Over connections that are there
        # for as long as that takes, so no worker inherits them.
        def lost(id)
          @belongings.take(id).each do |prefix, client, options|
            Namespace.new(prefix, link(client, options)).clear
          rescue *errors => e
            Isolation.debug("keys of worker #{id} are left to a later run: #{e.message}")
          end
        end

        # A connection of ours to where a client of the app has one, told in a way that can be written
        # down.
        def link(client, options) = const_get(client).link(options)

        # nil outside of workers.
        def worker
          @workers && @workers[Runner.worker_id]
        rescue *OUT_OF_REACH
          Ractors.worker
        end

        # At the end of each unit, for tests may do without Redis for hours.
        def renew = worker&.renew

        def write_down(...)
          @belongings.add(...) unless Isolation.threads?
        rescue *OUT_OF_REACH
          Ractors.write_down(...)
        end

        # Once per run and topic: one of the workers takes the turn. Always nil. Not to $stderr, which
        # may be what the test looks at.
        def mention(topic, text)
          Runner.say(text, STDERR) if @turns[topic].read_nonblock(1, exception: false) == '.' # rubocop:disable Style/GlobalStdStream
        rescue IOError, SystemCallError
          nil # it is taken, or a test has closed our pipe
        rescue *OUT_OF_REACH
          Runner.say(text)
        end

        def mention_left(whose, error)
          return if error.to_s.start_with?('READONLY') # a replica loses them along with its primary

          mention(:left, "keys of #{whose} stay in Redis, which says: #{error}")
        end

        # ReadOnlyError is what a replica answers.
        def command_errors = @command_errors ||= errors_named(:CommandError, :ReadOnlyError).freeze

        def errors = @errors ||= errors_named(:Error, :BaseError).freeze

        private

        def turn
          reader, writer = IO.pipe
          writer.write('.')
          writer.close
          reader
        end

        def in_use? = clients.any? || GEMS.keys.any? { |name| Detect.gem?(name) } || ENV.key?('REDIS_URL')

        # The ways to reach Redis: redis-client, which the redis gem since 5, Sidekiq and others
        # are built on, and the client of the redis gem before.
        def clients = client_classes.map { |client| client.respond_to?(:register) ? Middleware : LegacyClient }.uniq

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
        def separate_action_cable(worker)
          with_action_cable do |config|
            config.cable = config.cable.merge(channel_prefix: "#{worker.prefix}#{config.cable[:channel_prefix]}")
          end
        end

        # No prefix for each: one thread reads the WebSockets of all of them. A browser would be put down
        # for the channels of another worker, and wait for its messages in vain.
        def mention_shared_channels
          with_action_cable do
            mention(:channels, <<~TEXT.tr("\n", ' ').strip)
              all worker threads share the channels of Action Cable, so what a test broadcasts reaches those in others
              that listen to a channel of the same name. Tests that count messages need names of their own for streams,
              or FAST_RSPEC_WORKERS=1.
            TEXT
          end
        end

        # Once it is loaded, with its settings, if its messages go through Redis.
        def with_action_cable
          return unless defined?(::ActiveSupport)

          ::ActiveSupport.on_load(:action_cable) do
            yield self if cable && cable.fetch('adapter', 'redis') == 'redis'
          end
        end
      end
    end
  end
end
