# frozen_string_literal: true

module RSpec
  module Core
    module Parallel
      # What one worker runs at a time: a group with everything in it, only its own examples
      # (`own` is true), or only those at some positions in their order (`own` is a range).
      Unit = Struct.new(:group, :own) do
        attr_writer :examples

        # The units with these ids among the groups.
        def self.named(example_groups, ids)
          groups = example_groups.flat_map(&:descendants).to_h { |group| [group.id, group] }
          ids.map do |id|
            _, group_id, own, first, last = *id.match(/\A(.*?)( own(?: (\d+)-(\d+))?)?\z/)
            group = groups[group_id]
            raise ArgumentError, "nothing here is called #{id}; run the command as it was printed" unless group

            new(group, first ? (first.to_i - 1)..(last.to_i - 1) : !own.nil?)
          end
        end

        # The one with a position names examples only together with the seed.
        def id
          case own
          when Range then "#{group.id} own #{own.first + 1}-#{own.last + 1}"
          when true then "#{group.id} own"
          else group.id
          end
        end

        # The groups that report their start around the unit, outermost first.
        def enclosing_groups = (own ? group.parent_groups : group.parent_groups.drop(1)).reverse

        def groups = own ? [group] : group.descendants

        # The same list in every process, so that an index identifies an example.
        def examples
          @examples ||= own.is_a?(Range) ? group.ordered_examples[own] : groups.flat_map(&:filtered_examples)
        end

        def run(reporter)
          case own
          when Range then group.run_examples(reporter, examples)
          when true then group.run_examples(reporter)
          else group.run(reporter)
          end
        end
      end

      # Divides the groups into units. A group that takes longer than a worker's share of the run is
      # opened up, but only if it has no context hooks: those must see all of its examples in one
      # process. If its own examples alone take that long, they are divided as well, provided that
      # they are in random order, and so cannot count on the ones before them.
      class Plan
        # The units in serial order, between [:open, group] and [:close, group] steps for the
        # groups that were divided.
        attr_reader :steps, :units

        def initialize(example_groups, workers, log)
          groups = example_groups.reject { |group| group.descendant_filtered_examples.empty? }
          @estimates = FastRspec::Runner::Estimates.new(log, groups.map { |group| Parallel.log_group(group) })
          @fair_share = groups.sum { |group| cost(group, group.descendant_filtered_examples) } / workers.to_f
          @steps = []
          groups.each { |group| add(group) }
          @units = @steps.filter_map { |kind, unit| unit if kind == :unit }
        end

        private

        def add(group)
          return @steps << [:unit, Unit.new(group, false)] unless divide?(group)

          @steps << [:open, group]
          add_own_examples(group) if group.filtered_examples.any?
          group.ordering_strategy.order(group.children).each do |child|
            add(child) if child.descendant_filtered_examples.any?
          end
          @steps << [:close, group]
        end

        def divide?(group)
          return false if group.hooks.context_hooks? || !outsized?(group, group.descendant_filtered_examples)

          group.children.any? || divide_own?(group)
        end

        def add_own_examples(group)
          return @steps << [:unit, Unit.new(group, true)] unless divide_own?(group)

          examples = group.ordered_examples
          @estimates.cut(Parallel.log_group(group), examples.map(&:id), @fair_share / 2).each do |range|
            @steps << [:unit, Unit.new(group, range).tap { |unit| unit.examples = examples[range] }]
          end
        end

        def divide_own?(group)
          group.filtered_examples.size > 1 && group.ordering_strategy.is_a?(Ordering::Random) &&
            outsized?(group, group.filtered_examples)
        end

        # A little more than its share is still a fair one, and may be a rounding error.
        def outsized?(group, examples) = cost(group, examples) > @fair_share * 1.01

        def cost(group, examples)
          @estimates.seconds(Parallel.log_group(group), examples.size) { examples.map(&:id) }
        end
      end
    end
  end
end
