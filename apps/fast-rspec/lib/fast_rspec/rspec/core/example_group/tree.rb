# frozen_string_literal: true

module RSpec
  module Core
    class ExampleGroup
      # Navigating a group, its ancestors and its descendants.
      module Tree
        def examples = @examples ||= []

        def children = @children ||= []

        def filtered_examples = RSpec.world.filtered_examples[self]

        def descendant_filtered_examples
          @descendant_filtered_examples ||= filtered_examples + children.flat_map(&:descendant_filtered_examples)
        end

        def descendants
          @descendants ||= [self, *children.flat_map(&:descendants)]
        end

        # Innermost first, including the group itself.
        def parent_groups
          @parent_groups ||= ancestors.select { |ancestor| ancestor < ExampleGroup }
        end

        def top_level? = superclass == ExampleGroup

        def top_level_description = parent_groups.last.description

        def add_example(example)
          reset_memoized
          examples << example
        end

        def remove_example(example)
          reset_memoized
          examples.delete(example)
        end

        # @private
        def reset_memoized
          @descendant_filtered_examples = @descendants = @parent_groups = @declaration_locations = nil
        end

        # @private
        # Depth first; a group for which the block is true is not descended into.
        def traverse_tree_until(&block)
          return if yield(self)

          children.each { |child| child.traverse_tree_until(&block) }
        end

        # @private
        # Position among siblings, the last part of `file.rb[1:2:3]`.
        def next_runnable_index_for(file)
          return RSpec.world.num_example_groups_defined_in(file) + 1 if equal?(ExampleGroup)

          children.size + examples.size
        end

        # @private
        def declaration_locations
          @declaration_locations ||= [Metadata.location_tuple_from(own_metadata),
                                      *examples.map { |example| Metadata.location_tuple_from(example.metadata) },
                                      *children.flat_map(&:declaration_locations)]
        end
      end
    end
  end
end
