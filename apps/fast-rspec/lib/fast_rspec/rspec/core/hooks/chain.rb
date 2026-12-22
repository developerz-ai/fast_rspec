# frozen_string_literal: true

module RSpec
  module Core
    module Hooks
      # The hooks of one position for the examples of a group: its own and those of the groups
      # around it, in running order. Built once, so that running an example neither walks the
      # ancestors nor filters hooks that apply to every example.
      class Chain
        NONE = [].freeze

        class << self
          # Identifies the current set of hooks. Replaced rather than counted up, so that
          # threads cannot lose a change.
          attr_reader :generation

          def hooks_changed!
            @generation = Object.new
          end
        end
        @generation = Object.new

        # `items` holds the [hook, filters] pairs of each group.
        def initialize(items)
          @links = items.map do |pairs|
            pairs.all? { |_hook, filters| filters.empty? } ? [pairs.map(&:first).freeze, nil] : [nil, pairs.dup.freeze]
          end.freeze
        end

        # Yields the hooks that apply, chosen group by group just before they run: a hook may
        # change the example's metadata.
        def each(example, &)
          @links.each { |hooks, pairs| (hooks || matching(pairs, example)).each(&) }
        end

        def to_a(example)
          return NONE if @links.empty?

          @links.flat_map { |hooks, pairs| hooks || matching(pairs, example) }
        end

        private

        def matching(pairs, example)
          pairs.filter_map { |hook, filters| hook if filters.empty? || applies?(filters, example) }
        end

        # The first check settles most cases without building the example's metadata.
        def applies?(filters, example)
          filters.all? { |key, _value| example.tag?(key) } && MetadataFilter.apply?(:all?, filters, example.metadata)
        end
      end
    end
  end
end
