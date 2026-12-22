# frozen_string_literal: true

module RSpec
  module Core
    module Parallel
      # Ends the id of a unit with only the group's own examples.
      OWN = ' own'

      # What one worker runs at a time: a group with everything in it, or only its own examples.
      Unit = Struct.new(:group, :own_examples_only) do
        # The units with these ids among the groups.
        def self.named(example_groups, ids)
          groups = example_groups.flat_map(&:descendants).to_h { |group| [group.id, group] }
          ids.map do |id|
            own = id.end_with?(OWN)
            group = groups[own ? id.delete_suffix(OWN) : id]
            raise ArgumentError, "nothing here is called #{id}; run the command as it was printed" unless group

            new(group, own)
          end
        end

        def id = own_examples_only ? "#{group.id}#{OWN}" : group.id

        # The groups that report their start around the unit, outermost first.
        def enclosing_groups = (own_examples_only ? group.parent_groups : group.parent_groups.drop(1)).reverse

        def groups = own_examples_only ? [group] : group.descendants

        # The same list in every process, so that an index identifies an example.
        def examples = @examples ||= groups.flat_map(&:filtered_examples)

        def run(reporter)
          own_examples_only ? group.run_examples(reporter) : group.run(reporter)
        end
      end

      # Divides the groups into units. A group too large for an even split is opened up, but
      # only if it has no context hooks: those must see all of its examples in one process.
      class Plan
        # The units in serial order, between [:open, group] and [:close, group] steps for the
        # groups that were divided.
        attr_reader :steps, :units

        def initialize(example_groups, workers)
          groups = example_groups.reject { |group| group.descendant_filtered_examples.empty? }
          total = groups.sum { |group| group.descendant_filtered_examples.size }
          @fair_share = (total.to_f / workers).ceil
          @steps = []
          groups.each { |group| add(group) }
          @units = @steps.filter_map { |kind, unit| unit if kind == :unit }
        end

        private

        def add(group)
          return @steps << [:unit, Unit.new(group, false)] unless divide?(group)

          @steps << [:open, group]
          @steps << [:unit, Unit.new(group, true)] if group.filtered_examples.any?
          group.ordering_strategy.order(group.children).each do |child|
            add(child) if child.descendant_filtered_examples.any?
          end
          @steps << [:close, group]
        end

        def divide?(group)
          group.children.any? && group.descendant_filtered_examples.size > @fair_share && !group.hooks.context_hooks?
        end
      end
    end
  end
end
