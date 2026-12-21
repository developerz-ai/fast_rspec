# frozen_string_literal: true

module RSpec
  module Core
    class Configuration
      # Blocks that change the metadata of matching groups and examples as they are defined.
      module DerivedMetadata
        MAX_ROUNDS = 200

        def define_derived_metadata(*filters, &block)
          @derived_metadata_blocks.append(block, metadata_from(filters))
        end

        def when_first_matching_example_defined(*filters)
          filters = metadata_from(filters)
          callback = lambda do |metadata|
            # Groups match too; only the first *example* counts.
            next unless metadata.key?(:example_group)

            @derived_metadata_blocks.delete(callback, filters)
            yield
          end
          @derived_metadata_blocks.append(callback, filters)
        end

        # @private
        # False only if no block can apply to the example.
        def derived_metadata_for?(example)
          @derived_metadata_blocks.relevant_to?(example) || @derived_metadata_blocks.unconditional?
        end

        # @private
        # A block may add metadata that makes further blocks match, so repeat until none is new.
        def apply_derived_metadata_to(metadata)
          done = nil
          MAX_ROUNDS.times do
            blocks = @derived_metadata_blocks.items_for(metadata)
            return if blocks.empty?

            done ||= {}.compare_by_identity
            block = blocks.find { |candidate| !done.key?(candidate) }
            return unless block

            block.call(metadata)
            done[block] = true
          end

          raise SystemStackError, 'Attempted to recursively derive metadata indefinitely.'
        end

        private

        def initialize_derived_metadata
          @derived_metadata_blocks = FilterableItemRepository::QueryOptimized.new(:any?)
        end
      end
    end
  end
end
