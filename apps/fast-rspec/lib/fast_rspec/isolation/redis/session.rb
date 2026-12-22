# frozen_string_literal: true

module FastRspec
  module Isolation
    module Redis
      # What a connection of the app has been told so far: the database it is on, by the app's
      # number, and whether it is in a transaction. Translates commands to the worker's part of the
      # server and what comes back.
      class Session
        # What to know of a command when its reply arrives.
        Sent = Struct.new(:name, :namespace, :previous_database)

        # They name a database, or reach into another one.
        ACROSS = %w[SELECT FLUSHALL SWAPDB MOVE COPY RESET].freeze

        # MOVE keeps a key's name, and namespaces are part of it. Needs Redis 6.2.
        MOVE = "if redis.call('COPY', KEYS[1], KEYS[2], 'DB', ARGV[1]) == 0 then return 0 end " \
               "return redis.call('DEL', KEYS[1])"

        attr_accessor :database

        def initialize(database)
          @database = database
          @queued = nil
        end

        # Rewrites the command, an array of strings, in place.
        def translate(command, share)
          raise Error, 'Redis session state is unknown after a failed pipeline; reconnect before continuing' if @invalid

          name = command.first.upcase
          previous_database = @database
          @transaction_origin = @database if name == 'MULTI' && !@transaction_origin
          if name == 'DISCARD' && @transaction_origin
            @database = @transaction_origin
            @transaction_origin = nil
          end
          slot = share.slot(@database)
          if ACROSS.include?(name) then __send__(name.downcase, command, share, slot)
          else slot&.namespace&.apply(name, command)
          end
          Sent.new(name, slot&.namespace, previous_database)
        end

        # A transaction's replies all come with its EXEC, in the order its commands were queued.
        def receive(sent, reply)
          @database = sent.previous_database if sent.name == 'SELECT' && reply.is_a?(Exception)
          case sent.name
          when 'MULTI' then @queued = []
          when 'DISCARD' then @queued = nil
          when 'EXEC' then return finish(reply)
          else
            return strip(sent, reply) unless @queued

            @queued << sent
          end
          reply
        end

        def invalidate! = @invalid = true

        private

        def strip(sent, reply) = sent.namespace ? sent.namespace.strip(sent.name, reply) : reply

        def finish(replies)
          queued = @queued
          @queued = nil
          @database = @transaction_origin if @transaction_origin && !replies.is_a?(Array)
          @transaction_origin = nil
          queued && replies.is_a?(Array) ? replies.zip(queued).map { |reply, sent| strip(sent, reply) } : replies
        end

        # The server has an answer to a database that it does not have.
        def select(command, share, _slot)
          raise Error, 'SELECT inside MULTI is not supported by Redis isolation' if @transaction_origin

          database = Integer(command[1], 10, exception: false)
          slot = share.slot(database)
          raise Error, "#{command.join(' ')}: cannot map database" unless slot

          @database = database
          command[1] = slot.number.to_s
        end

        # Of all databases on the server, those that are the worker's.
        def flushall(command, share, _slot)
          patterns = share.patterns
          return command[0] = 'FLUSHDB' if patterns.size == 2 && patterns.last == '*'

          command.replace(Namespace.emptying(patterns))
        end

        def swapdb(command, share, _slot)
          slots = command[1, 2].map { |database| share.slot(Integer(database, 10, exception: false)) }
          raise Error, "#{command.join(' ')}: cannot map database" unless slots.size == 2 && slots.all?
          return command[1, 2] = slots.map { |slot| slot.number.to_s } if slots.none?(&:namespace)

          raise Error, "#{command.join(' ')}: the server has too few databases for each worker to have that many of " \
                       'its own, and keys that share one with those of others cannot be swapped. Raise `databases` ' \
                       'in redis.conf, or lower FAST_RSPEC_WORKERS.'
        end

        def move(command, share, slot)
          target = share.slot(Integer(command[2], 10, exception: false))
          raise Error, "#{command.join(' ')}: cannot map database" unless target
          return command[2] = target.number.to_s unless slot.namespace || target.namespace

          key = command[1]
          command.replace(['EVAL', MOVE, '2', named(key, slot), named(key, target), target.number.to_s])
        end

        def copy(command, share, slot)
          option = (3...command.size).find { |index| command[index].casecmp?('DB') }
          target = option ? share.slot(Integer(command[option + 1], 10, exception: false)) : slot
          raise Error, "#{command.join(' ')}: cannot map database" unless target

          command[1] = named(command[1], slot)
          command[2] = named(command[2], target)
          command[option + 1] = target.number.to_s if option
        end

        def named(key, slot) = slot.namespace ? slot.namespace.add(key) : key

        def reset(*) = raise(Error, "RESET would put the connection on database 0, which is not the worker's")
      end
    end
  end
end
