# frozen_string_literal: true

require 'monitor'

module FastRspec
  module Isolation
    module Redis
      # The servers a worker has connected to, with its Share of each. A server may go by several
      # addresses, `localhost` and `127.0.0.1` for example.
      class Servers
        def initialize(urls)
          @urls = urls
          @shares = {}.freeze
          @by_run = {}
          @lock = Monitor.new
        end

        # The block opens a Link to a server that is new here.
        def share(address)
          return @shares[address] if @shares.key?(address)

          @lock.synchronize do
            next @shares[address] if @shares.key?(address)

            share = share_of(yield)
            @shares = @shares.merge(address => share).freeze
            @urls.move(address, share) if share && !Isolation.threads?
            share
          end
        end

        def release
          @by_run.each_value do |share|
            share.release
          rescue *Redis.errors => e
            Isolation.debug("a Redis server is gone: #{e.message}")
          end
        end

        private

        def share_of(link)
          info = link.ask('INFO').to_s
          # Sentinels only tell where the server is. A node of a cluster has the one database.
          return link.close && nil if info.match?(/^redis_mode:(?!standalone)/)
          raise Error, REPLICA if info.match?(/^role:slave/)

          run = info[/^run_id:(\w+)/, 1] || link
          link.close if @by_run.key?(run)
          @by_run[run] ||= Share.new(link, @urls.databases)
        rescue StandardError
          link.close
          raise
        end

        REPLICA = 'workers cannot get databases of their own on a replica of a Redis server, which takes no writes. ' \
                  'Let the tests use the primary for everything, set FAST_RSPEC_WORKERS=1, or disable the ' \
                  'isolation with FAST_RSPEC_DISABLE=redis.'
        private_constant :REPLICA
      end
    end
  end
end
