# frozen_string_literal: true

module RSpec
  module Core
    # Strategies that decide the order of groups and examples.
    module Ordering
      # As defined.
      class Identity
        def order(items) = items
      end

      # Sorts by a hash of the seed and each item's id, so an item's position relative to
      # another never depends on what else is being run. Upstream uses the same hash
      # (Bob Jenkins' one-at-a-time), so a seed gives the same order there and here.
      class Random
        MASK = 0xFFFFFFFF

        def initialize(configuration)
          @configuration = configuration
          @used = false
        end

        def used? = @used

        # @private
        def used!
          @used = true
        end

        def order(items)
          used!
          seeded = absorb(0, @configuration.seed.to_s)
          # The ids of a group's examples differ after the last colon. What is before it is hashed
          # once for all of them.
          by_prefix = Hash.new { |hashes, prefix| hashes[prefix] = absorb(absorb(seeded, prefix), ':') }
          items.sort_by do |item|
            prefix, colon, index = item.id.rpartition(':')
            avalanche(absorb(colon.empty? ? seeded : by_prefix[prefix], index))
          end
        end

        private

        def absorb(hash, string)
          string.each_byte do |byte|
            hash = (hash + byte) & MASK
            hash = (hash + (hash << 10)) & MASK
            hash ^= hash >> 6
          end
          hash
        end

        def avalanche(hash)
          hash = (hash + (hash << 3)) & MASK
          hash ^= hash >> 11
          (hash + (hash << 15)) & MASK
        end
      end

      # Most recently changed files first.
      class RecentlyModified
        def order(items)
          items.sort_by { |item| -File.mtime(item.metadata[:absolute_file_path]).to_i }
        end
      end

      # Wraps the block given to `config.register_ordering`.
      class Custom
        def initialize(callable)
          @callable = callable
        end

        def order(items) = @callable.call(items)
      end

      # `--order name` is read before spec_helper has registered `name`.
      class Delayed
        def initialize(registry, name)
          @registry = registry
          @name = name
        end

        def order(items)
          @registry.fetch(@name) { raise "Undefined ordering strategy #{@name.inspect}" }.order(items)
        end
      end

      # Strategies by name; `:global` is the one groups use unless they ask for another.
      class Registry
        def initialize(configuration)
          @random = Random.new(configuration)
          @strategies = { defined: Identity.new, random: @random, recently_modified: RecentlyModified.new }
          @strategies[:global] = @strategies[:defined]
        end

        def fetch(name, &) = @strategies.fetch(name, &)

        def has_strategy?(name) = @strategies.key?(name)

        def register(name, strategy)
          @strategies[name] = strategy
        end

        def used_random_seed? = @random.used?
      end

      # Owns the seed and the global order; what the command line forces cannot be changed later.
      class ConfigurationManager
        MAX_SEED = 0xFFFF
        NAMES = { 'defined' => :defined, 'recently-modified' => :recently_modified }.freeze

        attr_reader :seed, :ordering_registry

        def initialize
          @ordering_registry = Registry.new(self)
          @seed = rand(MAX_SEED)
          @seed_forced = @order_forced = false
        end

        def seed_used? = ordering_registry.used_random_seed?

        def seed=(seed)
          return if @seed_forced

          register_ordering(:global, ordering_registry.fetch(:random))
          @seed = seed.to_i
        end

        def order=(type)
          name, seed = type.to_s.split(':')
          @seed = seed.to_i if seed
          name = name.include?('rand') ? :random : NAMES.fetch(name) { name.to_sym }
          register_ordering(:global, ordering_registry.fetch(name) { Delayed.new(ordering_registry, name) })
        end

        def force(hash)
          if hash.key?(:seed)
            self.seed = hash[:seed]
            @seed_forced = @order_forced = true
          elsif hash.key?(:order)
            self.order = hash[:order]
            @order_forced = true
          end
        end

        def register_ordering(name, strategy = nil, &block)
          return if @order_forced && name == :global

          ordering_registry.register(name, strategy || Custom.new(block))
        end
      end
    end
  end
end
