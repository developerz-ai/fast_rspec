# frozen_string_literal: true

module FastRspec
  module Isolation
    module Redis
      # What a connection of the app has been told so far: the database it is on, and whether it is
      # in a transaction.
      class Session
        # What to know of a command when its reply arrives.
        Sent = Struct.new(:name, :namespace, :reply)

        def initialize(database)
          @database = database
          @queued = nil
        end

        # Rewrites the command, an array of strings, in place. The block names the namespace on the
        # server, for commands that have to do with keys.
        def translate(command)
          name = command.first.upcase
          follow(name, command)
          return Sent.new(name) if KeyPositions::WITHOUT_KEYS.include?(name)

          namespace = yield
          Sent.new(name, namespace, namespace&.apply(name, command, @database))
        end

        # A transaction's replies all come with its EXEC, in the order its commands were queued.
        def receive(sent, reply)
          case sent.name
          when 'MULTI' then @queued = []
          when 'DISCARD' then @queued = nil
          when 'EXEC' then return finish(reply)
          else
            return restore(sent, reply) unless @queued

            @queued << sent
          end
          reply
        end

        private

        # What changes the database. A number that is none leads nowhere, as the server will say.
        def follow(name, command)
          case name
          when 'SELECT' then @database = Integer(command[1], 10, exception: false) || @database
          when 'RESET' then @database = 0
          end
        end

        def restore(sent, reply)
          return reply unless sent.namespace

          # An error stays one.
          sent.reply && reply.is_a?(String) ? sent.reply : sent.namespace.strip(sent.name, reply)
        end

        def finish(replies)
          queued = @queued
          @queued = nil
          queued && replies.is_a?(Array) ? replies.zip(queued).map { |reply, sent| restore(sent, reply) } : replies
        end
      end
    end
  end
end
