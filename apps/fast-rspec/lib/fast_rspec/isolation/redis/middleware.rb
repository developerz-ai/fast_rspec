# frozen_string_literal: true

module FastRspec
  module Isolation
    module Redis
      # Hooks into redis-client, which the redis gem (5+), Sidekiq and others are built on.
      # Clients created before the workers existed are covered too: no connection survives the fork.
      module Middleware
        module Config
          # A number or URL from the worker's environment stands for a database of the app.
          def initialize(url: nil, **options)
            database = Redis.meant(options[:db] || url)
            options[:db] = database if database
            super
          end

          # Without a SELECT the connection would be on database 0. What is selected gets
          # translated on its way.
          def connection_prelude
            return super unless Middleware.share(self)

            prelude = super.map(&:dup)
            prelude.any? { |command| command.first == 'SELECT' } ? prelude : prelude << %w[SELECT 0]
          end
        end

        # For a Link: the app's middlewares have no part in it, and neither have we.
        module Bare
          def middlewares_stack = ::RedisClient::BasicMiddleware
        end

        class << self
          def install
            ::RedisClient.register(self)
            [::RedisClient::Config, ::RedisClient::SentinelConfig].each { |config| config.prepend(Config) }
          end

          # The addresses and databases of the clients there are.
          def used
            ObjectSpace.each_object(::RedisClient::Config).map { |config| [address_of(config), config.db] }.uniq
          end

          def address(url) = ::RedisClient.config(url: url).then { |config| [address_of(config), config.db] }

          def link_to(url) = link(::RedisClient.config(url: url))

          def share(config)
            Redis.share(address_of(config)) { link(config) } unless config.is_a?(Bare)
          end

          private

          def address_of(config) = [config.path, config.host, config.port]

          # A sentinel's configuration has found out by now where the server is.
          def link(config)
            options = %i[path host port username password ssl ssl_params driver protocol connect_timeout]
                      .to_h { |name| [name, config.public_send(name)] }
            # With a name, version 2 of the protocol sends an AUTH that Redis before 6 does not know.
            options.delete(:username) if options[:username] == ::RedisClient::Config::DEFAULT_USERNAME
            Link.new(::RedisClient.new(::RedisClient.config(**options).extend(Bare)), :call_v) do |client, commands|
              client.pipelined { |pipeline| commands.each { |command| pipeline.call_v(command) } }
            end
          end
        end

        def connect(config)
          @fast_rspec_session = Session.new(config.db)
          @fast_rspec_share = Middleware.share(config)
          @fast_rspec_prelude = !@fast_rspec_share.nil?
          super
        end

        # Commands are rewritten in place because redis-client sends the array it was called
        # with, not the one a middleware yields. `super` is the middleware registered before.
        def call(command, config)
          share = fast_rspec_share(config) or return super
          sent = fast_rspec_translate(command, [command], share)
          @fast_rspec_session.receive(sent.first, super)
        rescue StandardError => e
          if sent
            @fast_rspec_session.receive(sent.first, e)
            @fast_rspec_session.invalidate!
          end
          raise
        end

        def call_pipelined(commands, config)
          share = fast_rspec_share(config) or return super
          if @fast_rspec_prelude
            @fast_rspec_prelude = false
            commands.each { |command| @fast_rspec_session.translate(command, share) }
            return super
          end

          sent = fast_rspec_translate(commands, commands, share)
          sent.zip(super).map { |command, reply| @fast_rspec_session.receive(command, reply) }
        rescue StandardError
          @fast_rspec_session&.invalidate!
          raise
        end

        private

        # A connection stays with its server, and a forked worker's with the worker. A thread's may
        # be used by the next one.
        def fast_rspec_share(config) = Isolation.threads? ? Middleware.share(config) : @fast_rspec_share

        # `call` is what redis-client was called with. It is here a second time when it is sent again
        # after a reconnect, which may be to another database than the one selected before.
        def fast_rspec_translate(call, commands, share)
          @fast_rspec_session ||= Session.new(client.config.db) # it was connected before there were workers
          if @fast_rspec_call.equal?(call)
            commands.zip(@fast_rspec_originals) { |command, original| command.replace(original) }
          else
            @fast_rspec_call = call
            @fast_rspec_originals = commands.map(&:dup)
          end
          commands.map { |command| @fast_rspec_session.translate(command, share) }
        end
      end
    end
  end
end
