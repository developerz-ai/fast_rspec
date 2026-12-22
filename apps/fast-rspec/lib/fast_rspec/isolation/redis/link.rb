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
        # several and returns their replies; it raises the error of any.
        def initialize(client, verb, &together)
          @client = client
          @verb = verb
          @together = together
          @lock = Monitor.new
        end

        def call(*command) = @lock.synchronize { @client.public_send(@verb, command) }

        # The reply to a command that is about one database.
        def call_in(database, *command)
          @lock.synchronize { @together.call(@client, [['SELECT', database.to_s], command]) }.last
        end

        # The same, but nil when the server does not know the command, or does not let this user have
        # it, or has no such database.
        def ask(*command)
          call(*command)
        rescue *Redis.command_errors
          nil
        end

        def ask_in(database, *command)
          call_in(database, *command)
        rescue *Redis.command_errors
          nil
        end

        def close = @client.close
      end
    end
  end
end
