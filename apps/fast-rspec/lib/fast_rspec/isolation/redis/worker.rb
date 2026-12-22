# frozen_string_literal: true

require 'monitor'
require 'securerandom'

module FastRspec
  module Isolation
    module Redis
      # A worker's prefix, the same on every server, however it is addressed, and in the processes
      # that its tests fork. Random, for process ids repeat themselves in containers.
      class Worker
        attr_reader :prefix

        def initialize
          @prefix = "#{Namespace::START}#{SecureRandom.hex(6)}:"
          @namespaces = {}.freeze
          @lock = Monitor.new
        end

        # The worker's part of a server; nil for a node of a cluster. The block opens a Link to it.
        def namespace(address)
          return @namespaces[address] if @namespaces.key?(address)

          @lock.synchronize do
            next @namespaces[address] if @namespaces.key?(address)

            link = yield
            namespace = Namespace.new(@prefix, link) unless link.ask('INFO').to_s.match?(/^redis_mode:cluster/)
            @namespaces = @namespaces.merge(address => namespace).freeze
            namespace
          end
        end

        def clear
          @namespaces.each_value do |namespace|
            namespace&.clear
          rescue *Redis.errors => e
            Isolation.debug("keys of this run are left in Redis: #{e.message}")
          end
        end
      end
    end
  end
end
