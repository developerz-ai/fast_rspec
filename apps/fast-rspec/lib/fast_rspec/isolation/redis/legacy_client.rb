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

          # The addresses and databases of the clients there are.
          def used = ObjectSpace.each_object(::Redis::Client).map { |client| [address_of(client), client.db] }.uniq

          def address(url) = ::Redis::Client.new(url: url).then { |client| [address_of(client), client.db] }

          def link_to(url) = link(::Redis::Client.new(url: url))

          def share(client)
            Redis.share(address_of(client)) { link(client) } unless client.options[BARE] || in_memory?(client)
          end

          private

          # fakeredis is a driver that keeps the data in the process, and so in the worker.
          def in_memory?(client)
            defined?(::Redis::Connection::Memory) && client.options[:driver] == ::Redis::Connection::Memory
          end

          def address_of(client) = [client.path, client.host, client.port]

          # Connecting has replaced the name a sentinel knows a server by with its address.
          def link(client)
            options = client.options.merge(BARE => true, db: 0, id: nil, logger: nil, sentinels: nil)
            Link.new(::Redis::Client.new(options), :call) do |bare, commands|
              bare.process(commands) { commands.map { bare.read } }.map { |reply| Exception === reply ? nil : reply }
            end
          end
        end

        # A database 0 is not selected, being where every connection starts.
        def connect
          super.tap { call([:select, db]) if db.zero? && LegacyClient.share(self) }
        end

        # Called with what `process` was given, which is left as it is for another attempt.
        def write(command)
          share = LegacyClient.share(self) or return super

          fast_rspec_begin unless @fast_rspec_session # it was connected before there were workers
          command = command.flatten.map(&:to_s)
          @fast_rspec_sent << @fast_rspec_session.translate(command, share)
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

        # A number or URL from the worker's environment stands for a database of the app.
        def _parse_options(options)
          parsed = super
          return parsed if options[:_parsed]

          named = options.values_at(:db, 'db', :url, 'url').compact.first || ENV.fetch('REDIS_URL', nil)
          database = Redis.meant(named)
          database ? parsed.merge(db: database) : parsed
        end
      end
    end
  end
end
