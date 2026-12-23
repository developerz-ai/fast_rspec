# frozen_string_literal: true

module FastRspec
  module Isolation
    module Redis
      # What a connection of the app has been told so far: the database it is on, those that it will be
      # on if the server agrees, and whether it is in a transaction.
      class Session
        # What to know of a command when its reply arrives.
        Sent = Struct.new(:name, :namespace, :reply, :database)

        def initialize(database)
          @databases = [database]
          @queued = nil
        end

        # Rewrites the command, an array of strings, in place. The block names the namespace on the
        # server, for commands that have to do with keys.
        def translate(command)
          name = command.first.upcase
          database = destination(name, command)
          @databases |= [database] if database
          return Sent.new(name, nil, nil, database) if KeyPositions::WITHOUT_KEYS.include?(name)

          namespace = yield
          Worker.refuse(name) if namespace.nil? && Worker::FLUSHES.include?(name)
          Sent.new(name, namespace, namespace&.apply(name, command, @databases))
        end

        # A transaction's replies all come with its EXEC, in the order its commands were queued.
        def receive(sent, reply)
          case sent.name
          when 'MULTI' then @queued = [] unless reply.is_a?(Exception)
          when 'DISCARD', 'EXEC' then return finish(reply)
          else
            return restore(sent, reply) if @queued.nil? || reply.is_a?(Exception) # which EXEC says nothing about

            @queued << sent
          end
          reply
        end

        private

        # What changes the database.
        def destination(name, command)
          case name
          when 'SELECT' then Integer(command[1], 10, exception: false)
          when 'RESET' then 0
          end
        end

        def restore(sent, reply)
          @databases = reply.is_a?(Exception) ? @databases.first(1) : [sent.database] if sent.database
          return reply unless sent.namespace

          # An error stays one.
          sent.reply && reply.is_a?(String) ? sent.reply : sent.namespace.strip(sent.name, reply)
        end

        def finish(replies)
          queued = @queued
          @queued = nil
          return replies.zip(queued).map { |reply, sent| restore(sent, reply) } if queued && replies.is_a?(Array)

          @databases = @databases.first(1) # nothing has come of the transaction
          replies
        end
      end
    end
  end
end
