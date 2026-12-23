# frozen_string_literal: true

require 'monitor'

module FastRspec
  module Isolation
    module Redis
      # A worker's prefix, the same on every server, however it is addressed, and in the processes
      # that its tests fork.
      class Worker
        # What a server says that could answer at another time, or to somebody else.
        LATER = /\A(?!ERR|NOPERM)/

        attr_reader :prefix

        def initialize
          @prefix = "#{Namespace::START}#{Isolation.token}:"
          @namespaces = {}.freeze
          @lock = Monitor.new
        end

        # The worker's part of a server; nil where all workers share it. The block returns what
        # Redis.link takes.
        def namespace(address)
          return @namespaces[address] if @namespaces.key?(address)

          @lock.synchronize do
            next @namespaces[address] if @namespaces.key?(address)

            client, options = yield
            namespace = part_of(address, Redis.link(client, options))
            Redis.write_down(@prefix, client, options) if namespace
            @namespaces = @namespaces.merge(address => namespace).freeze
            namespace
          end
        end

        def renew = @namespaces.each_value { |namespace| namespace&.renew }

        def clear
          @namespaces.each_value do |namespace|
            namespace&.clear
          rescue *Redis.command_errors => e
            Redis.mention_left('this run', e)
          rescue *Redis.errors => e
            Isolation.debug("keys of this run are left in Redis: #{e.message}") # or the suite has stopped it
          end
        end

        private

        # A node of a cluster is shared, which has been said. So is a server that does not do what it
        # takes, or not for this user.
        def part_of(address, link)
          return if link.ask('INFO').to_s.match?(/^redis_mode:cluster/)

          link.call('EVAL', Scripts::REQUIREMENTS, '0', "#{@prefix}x")
          Namespace.new(@prefix, link)
        rescue *Redis.command_errors => e
          raise if LATER.match?(e.to_s)

          Redis.mention(:shared, <<~TEXT.tr("\n", ' ').strip)
            all workers share the keys on the Redis server #{address.compact.join(':')}, so tests may disturb each other:
            a FLUSHDB or FLUSHALL in one of them deletes the keys of all, as well as any others that are there.
            Telling them apart takes Redis or Valkey, and a user with a right to EVAL, SCAN, TIME, COMMAND and
            keys named #{Namespace::START}*. The server says: #{e}
          TEXT
        end
      end
    end
  end
end
