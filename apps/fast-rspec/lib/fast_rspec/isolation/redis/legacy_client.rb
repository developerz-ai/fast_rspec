# frozen_string_literal: true

module FastRspec
  module Isolation
    module Redis
      # Hooks into the redis gem before version 5, which has a client of its own: the commands
      # pass through where it writes them to the connection, the replies where it reads them.
      module LegacyClient
        # Set in the options of a Link.
        BARE = :fast_rspec_bare

        class << self
          def install = ::Redis::Client.prepend(self)

          def worker(client) = (Redis.worker unless client.options[BARE] || in_memory?(client))

          # Connecting has replaced the name a sentinel knows a server by with its address.
          def namespace(worker, client)
            worker.namespace([client.path, client.host, client.port]) { [:LegacyClient, options_of(client)] }
          end

          def link(options)
            Link.new(::Redis::Client.new(options), :call) do |bare, commands|
              replies = bare.process(commands) { commands.map { bare.read } }
              replies.each { |reply| raise reply if reply.is_a?(::Redis::CommandError) }
            end
          end

          private

          # fakeredis is a driver that keeps the data in the process, and so in the worker.
          def in_memory?(client)
            defined?(::Redis::Connection::Memory) && client.options[:driver] == ::Redis::Connection::Memory
          end

          def options_of(client)
            client.options.merge(BARE => true, db: 0, id: nil, logger: nil, sentinels: nil, reconnect_attempts: 1)
          end
        end

        # A pipeline is written command by command. None may have gone out when a later one is refused.
        def process(commands)
          worker = LegacyClient.worker(self) or return super
          flush = commands.map { |command| command.flatten.first.to_s.upcase }.intersection(Worker::FLUSHES).first
          ensure_connected { LegacyClient.namespace(worker, self) || Worker.refuse(flush) } if flush
          super
        end

        # Called with what `process` was given, which is left as it is for another attempt.
        def write(command)
          worker = LegacyClient.worker(self) or return super

          fast_rspec_begin unless @fast_rspec_session # it was connected before there were workers
          command = command.flatten.map(&:to_s)
          @fast_rspec_sent << @fast_rspec_session.translate(command) { LegacyClient.namespace(worker, self) }
          super
        end

        def read
          reply = super
          sent = @fast_rspec_sent&.shift
          sent ? @fast_rspec_session.receive(sent, reply) : reply
        end

        protected

        def establish_connection
          fast_rspec_begin
          super
        end

        def fast_rspec_begin
          @fast_rspec_session = Session.new(db)
          @fast_rspec_sent = []
        end
      end
    end
  end
end
