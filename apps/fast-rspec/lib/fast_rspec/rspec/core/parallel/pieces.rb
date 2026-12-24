# frozen_string_literal: true

module RSpec
  module Core
    module Parallel
      # What a group can be divided into, among workers or among machines.
      module Pieces
        class << self
          # Context hooks have to see all examples of their group in one process.
          def inseparable?(group) = group.hooks.context_hooks?

          # Examples in a random order cannot count on the ones before them.
          def any_order?(group) = group.ordering_strategy.is_a?(Ordering::Random)

          # The ids of the examples in lists of those that stay together. In the order of definition, which no
          # seed changes.
          def of(group)
            return [group.descendant_filtered_examples.map(&:id)] if inseparable?(group)

            own = group.filtered_examples.map(&:id)
            own = any_order?(group) ? own.zip : [own]
            (own + group.children.flat_map { |child| of(child) }).reject(&:empty?)
          end

          # Returns what tells one of these groups, or some of its examples, from any other in its place: what it is
          # called, and its examples only if they are not all of them or another group in the file has the same name.
          # Many a suite has the time or a random number in the name of an example, which does no harm elsewhere.
          def titles_in(groups)
            names = groups.map { |group| name_of(group) }.tally
            lambda do |group, ids|
              ids = ids&.to_set
              next name_of(group) if ids.nil? && names.fetch(name_of(group)) == 1

              examples = group.descendant_filtered_examples
              examples = examples.select { |example| ids.include?(example.id) } if ids
              examples.flat_map { |one| [one.example_group.own_metadata[:full_description], one.given_name] }
            end
          end

          def name_of(group) = group.own_metadata.values_at(:description, :file_path)

          # From here on the group has no other examples than these, as if a filter had left them out.
          def keep(group, ids)
            ids = ids.to_set
            groups = group.descendants
            groups.each do |one|
              RSpec.world.filtered_examples[one] = one.filtered_examples.select { |example| ids.include?(example.id) }
            end
            groups.each(&:reset_memoized)
          end
        end
      end
    end
  end
end
