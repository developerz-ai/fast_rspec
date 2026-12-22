# frozen_string_literal: true

module RSpec
  module Core
    module Hooks
      # The hooks of one position for the examples of a group: its own and those of the groups
      # around it, in running order. Built once, so that running an example neither walks the
      # ancestors nor filters hooks that apply to every example.
      class Chain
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
          @links = items.map { |pairs| Link.new(pairs) }.freeze
        end

        # Yields the hooks that apply, chosen group by group just before they run: a hook may
        # change the example's metadata.
        def each(example, &)
          @links.each { |link| link.hooks_for(example).each(&) }
        end

        def to_a(example)
          return @links.first.hooks_for(example) if @links.one?

          @links.flat_map { |link| link.hooks_for(example) }
        end

        # The hooks of one group.
        class Link
          NONE = [].freeze

          def initialize(pairs)
            @unfiltered = pairs.map(&:first).freeze if pairs.all? { |_hook, filters| filters.empty? }
            return if @unfiltered

            @pairs = pairs.dup.freeze
            # One key of each hook. Most examples have none of them, which rules out every hook.
            @keys = pairs.map { |_hook, filters| filters.first&.first }.uniq.freeze
          end

          def hooks_for(example)
            return @unfiltered if @unfiltered
            return NONE if @keys.none? { |key| key.nil? || example.tag?(key) }

            @pairs.filter_map { |hook, filters| hook if filters.empty? || applies?(filters, example) }
          end

          private

          # The first check settles most cases without building the example's metadata.
          def applies?(filters, example)
            filters.all? { |key, _value| example.tag?(key) } &&
              MetadataFilter.apply?(:all?, filters, example.metadata)
          end
        end
        private_constant :Link
      end
    end
  end
end
