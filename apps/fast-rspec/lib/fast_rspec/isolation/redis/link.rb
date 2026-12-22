# frozen_string_literal: true

require 'monitor'

module FastRspec
  module Isolation
    module Redis
      # A connection of our own beside the app's: what is asked over it shows up in no middleware
      # of the app, and in none of its transactions.
      class Link
        # `verb` is the client's method that takes a command as one array. The block is given
        # several and returns their replies; it may raise the error of any.
        def initialize(client, verb, &together)
          @client = client
          @verb = verb
          @together = together
          @lock = Monitor.new
        end

        def call(*command) = @lock.synchronize { @client.public_send(@verb, command) }

        # nil when the server does not know the command, or does not let this user have it.
        def ask(*command)
          call(*command)
        rescue *Redis.command_errors
          nil
        end

        # The replies to several commands that nobody else's come between, in one round trip.
        def ask_all(*commands)
          @lock.synchronize { @together.call(@client, commands) }
        rescue *Redis.command_errors
          @lock.synchronize { commands.map { |command| ask(*command) } }
        end

        # The replies to commands that are about one database.
        def ask_in(database, *commands) = ask_all(['SELECT', database.to_s], *commands).drop(1)

        def close = @client.close
      end
    end
  end
end
