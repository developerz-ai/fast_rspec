# frozen_string_literal: true

module FastRspec
  module Isolation
    module Redis
      # Hooks into redis-client, which the redis gem (5+), Sidekiq and others are built on.
      # Clients created before the workers existed are covered too.
      module Middleware
        # For a Link: the app's middlewares have no part in it, and neither have we.
        module Bare
          def middlewares_stack = ::RedisClient::BasicMiddleware
        end

        class << self
          def install = ::RedisClient.register(self)

          # A sentinel's configuration has found out by now where the server is.
          def namespace(worker, config)
            worker.namespace([config.path, config.host, config.port]) { [:Middleware, options_of(config)] }
          end

          def link(options)
            bare = ::RedisClient.config(**options, reconnect_attempts: 1).extend(Bare)
            Link.new(::RedisClient.new(bare), :call_v) do |client, commands|
              client.pipelined { |pipeline| commands.each { |command| pipeline.call_v(command) } }
            end
          end

          private

          def options_of(config)
            options = %i[path host port username password ssl ssl_params driver protocol
                         connect_timeout read_timeout write_timeout].to_h { |name| [name, config.public_send(name)] }
            # With a name, version 2 of the protocol sends an AUTH that Redis before 6 does not know.
            options.delete(:username) if options[:username] == ::RedisClient::Config::DEFAULT_USERNAME
            options
          end
        end

        def connect(config)
          @fast_rspec_session = Session.new(config.db)
          @fast_rspec_worker = nil # the server may be another one
          super
        end

        # Commands are rewritten in place because redis-client sends the array it was called
        # with, not the one a middleware yields. `super` is the middleware registered before.
        def call(command, config)
          worker = Redis.worker or return super
          sent = fast_rspec_translate(command, [command], worker, config)
          @fast_rspec_session.receive(sent.first, super)
        rescue ::RedisClient::CommandError => e
          @fast_rspec_session.receive(sent.first, e) if sent
          raise fast_rspec_error(e), cause: e.cause
        end

        def call_pipelined(commands, config)
          worker = Redis.worker or return super
          sent = fast_rspec_translate(commands, commands, worker, config)
          sent.zip(super).map { |command, reply| @fast_rspec_session.receive(command, reply) }
        rescue ::RedisClient::CommandError => e
          raise fast_rspec_error(e), cause: e.cause
        end

        private

        # `call` is what redis-client was called with. It is here a second time when it is sent again
        # after a reconnect, which may be to another database than the one selected before. What is
        # sent to set up that connection comes in between, but has nothing to rewrite.
        def fast_rspec_translate(call, commands, worker, config)
          @fast_rspec_session ||= Session.new(config.db) # it was connected before there were workers
          if @fast_rspec_call.equal?(call)
            commands.zip(@fast_rspec_originals) { |command, original| command.replace(original) }
          end
          originals = commands.map(&:dup)
          sent = commands.map do |command|
            @fast_rspec_session.translate(command) { fast_rspec_namespace(worker, config) }
          end
          unless commands == originals
            @fast_rspec_call = call
            @fast_rspec_originals = originals
          end
          sent
        end

        # Names keys as the app does.
        def fast_rspec_error(error) = @fast_rspec_namespace ? @fast_rspec_namespace.strip_error(error) : error

        def fast_rspec_namespace(worker, config)
          unless @fast_rspec_worker.equal?(worker)
            @fast_rspec_namespace = Middleware.namespace(worker, config)
            @fast_rspec_worker = worker
          end
          @fast_rspec_namespace
        end
      end
    end
  end
end
