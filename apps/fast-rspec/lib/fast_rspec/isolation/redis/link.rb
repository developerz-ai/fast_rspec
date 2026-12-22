# frozen_string_literal: true

require 'monitor'

module FastRspec
  module Isolation
    module Redis
      # A connection of our own beside the app's: what is asked over it shows up in no middleware
      # of the app, and in none of its transactions. As patient as the app's, and it may be lost at
      # any time: nothing depends on it but the answers.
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

        # The replies to commands that are about one database.
        def ask_in(database, *commands)
          commands.unshift(['SELECT', database.to_s])
          @lock.synchronize { @together.call(@client, commands) }.drop(1)
        rescue *Redis.command_errors
          []
        end

        def close = @client.close
      end
    end
  end
end
