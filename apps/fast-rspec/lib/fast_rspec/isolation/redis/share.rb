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
        def initialize(_link, _known)
          raise Error, 'Redis isolation requires an enforced private server; shared servers cannot be safely isolated'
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
          Isolation.debug("Redis database #{database} is kept under a prefix in database #{number}")
          Slot.new(number, Namespace.new("#{Namespace::START}#{id}:#{database}:", @link))
        end

        # An unpredictable prefix avoids claiming an application's existing keys.
        def id = @id ||= SecureRandom.hex(16)
      end
    end
  end
end
