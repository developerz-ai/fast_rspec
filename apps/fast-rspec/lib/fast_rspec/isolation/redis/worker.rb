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

        # How it says that this user may not do something. Redis 6 calls them "the user executing the script".
        NO_RIGHT = /permissions|user executing/i

        # They take everybody's keys along.
        FLUSHES = %w[FLUSHDB FLUSHALL SWAPDB].each(&:freeze).freeze

        # Where the workers share their keys, a flush in one test deletes those that others are using, and
        # they fail at random. No run in one process does that, so it is not sent. Not an error of the
        # client's, for Rails.cache keeps those to itself. What is in a script is not looked at.
        def self.refuse(name)
          raise Isolation::Error, <<~TEXT.tr("\n", ' ').strip
            fast_rspec does not send #{name}: all workers share the keys on this Redis server, so it would take those that
            other tests are using. Allow the user of Redis to use EVAL, SCAN, TIME, COMMAND and keys named
            #{Namespace::START}*, and each worker has keys of its own (but not on a Redis Cluster or Dragonfly). Or run with
            FAST_RSPEC_WORKERS=1, or with FAST_RSPEC_DISABLE=redis if each worker has a Redis of its own already.
          TEXT
        end

        attr_reader :prefix

        def initialize(prefix = "#{Namespace::START}#{Isolation.token}:")
          @prefix = prefix.freeze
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
          Ractors.servers.each do |client, options|
            namespace(options.values_at(:path, :host, :port)) { [client, options] }
          end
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
            all workers share the keys on the Redis server #{address.compact.join(':')}, so tests may disturb each other,
            and FLUSHDB, FLUSHALL and SWAPDB are refused.
            Telling them apart takes #{missing(e.to_s)}. With FAST_RSPEC_DISABLE=redis nothing is refused and this is not
            said: for a suite that gives each worker a Redis database of its own, or never flushes. The server says: #{e}
          TEXT
        end

        def missing(reason)
          if NO_RIGHT.match?(reason)
            return "a user with a right to EVAL, SCAN, TIME, COMMAND and keys named #{Namespace::START}*"
          end

          'a server that allows SCAN, TIME and COMMAND in scripts, as Redis and Valkey do and Dragonfly does not'
        end
      end
    end
  end
end
