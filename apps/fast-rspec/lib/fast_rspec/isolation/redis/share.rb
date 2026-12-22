# frozen_string_literal: true

require 'monitor'
require 'securerandom'

module FastRspec
  module Isolation
    module Redis
      # A worker's part of one server: where the app's databases are kept for this worker.
      #
      # A logical database of the worker's own is the real thing, down to the keys a script makes
      # up. Redis has 16 unless told otherwise, so every worker gets as many of them as there are
      # for all, and the rest of the app's databases get a key prefix in one that all workers share.
      # Threads may share a client and with it the database it is connected to: they get prefixes
      # only, each in the database the app asked for.
      class Share
        # Where one of the app's databases is; `namespace` is nil where all of the database is.
        Slot = Struct.new(:number, :namespace)

        # What a server has that does not tell.
        DATABASES = 16
        NEVER_HANDED_OUT = 2

        # `known` are the app's databases known in advance. They come first, in every worker alike.
        def initialize(link, known)
          @link = link
          @count = count
          own = Isolation.threads? ? 0 : [(@count - NEVER_HANDED_OUT) / FastRspec.configuration.workers, 1].max
          @reserved = known.first(own)
          @unreserved = own - @reserved.size
          @claims = Claims.new(link, @count, known)
          @slots = {}.freeze
          @lock = Monitor.new
        end

        # nil for a database the server does not have.
        def slot(database)
          @slots[database] || @lock.synchronize { @slots[database] || add(database) }
        end

        # The number of the first database of the worker's own, if it has any.
        def main = own.each_value.first&.number

        # The arguments of Namespace::EMPTY for everything the app may have written.
        def patterns(slots = @slots.values)
          slots.flat_map { |slot| [slot.number.to_s, slot.namespace ? slot.namespace.pattern : '*'] }
        end

        # Leaves nothing behind.
        def release
          prefixed = @slots.values.select(&:namespace)
          @link.ask(*Namespace.emptying(patterns(prefixed))) if prefixed.any?
          @claims.release
          @link.close
        end

        private

        # CONFIG is off limits on many a hosted server.
        def count
          told = Array(@link.ask('CONFIG', 'GET', 'databases')).flatten.last.to_i
          return told if told.positive?

          @link.ask('SELECT', (DATABASES - 1).to_s) ? DATABASES : 1
        end

        def add(database)
          return unless database && database >= 0 && database < @count

          number = @claims.take if own?(database)
          slot = number ? Slot.new(number) : prefixed(database)
          @slots = @slots.merge(database => slot).freeze
          slot
        end

        def own?(database) = @reserved.include?(database) || (own.keys - @reserved).size < @unreserved

        def own = @slots.reject { |_database, slot| slot.namespace }

        def prefixed(database)
          number = Isolation.threads? ? database : @count - 1
          remove_leftovers(number) if @slots.each_value.none? { |slot| slot.namespace && slot.number == number }
          Isolation.debug("Redis database #{database} is kept under a prefix in database #{number}")
          Slot.new(number, Namespace.new("#{Namespace::START}#{id}:#{database}:", @link))
        end

        # Unique among the clients of a server for as long as it runs.
        def id = @id ||= (@link.ask('CLIENT', 'ID') || SecureRandom.hex(8)).to_s

        # Keys whose owner is no client any more: a worker was killed. A client that is newer than
        # this one may be missing from the list, which was made before it came.
        def remove_leftovers(number)
          clients = @link.ask('CLIENT', 'LIST')&.scan(/^id=(\d+)/)&.flatten
          return unless clients

          keys = @link.ask_in(number, ['KEYS', "#{Namespace::START}*"]).first
          gone = Array(keys).select { |key| gone?(key[Namespace::OWNER, 1], clients) }
          @link.ask_in(number, ['DEL', *gone]) if gone.any?
        end

        def gone?(owner, clients) = owner && (owner == id || (owner.to_i < id.to_i && !clients.include?(owner)))
      end
    end
  end
end
