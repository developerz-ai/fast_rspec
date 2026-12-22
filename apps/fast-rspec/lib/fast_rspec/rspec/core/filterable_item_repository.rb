# frozen_string_literal: true

module RSpec
  module Core
    # Hooks and modules registered with metadata filters, looked up by an example's metadata.
    module FilterableItemRepository
      # For groups: many registrations, few lookups.
      class UpdateOptimized
        attr_reader :items_and_filters

        def initialize(applies_predicate)
          @applies_predicate = applies_predicate
          @items_and_filters = []
        end

        def append(item, metadata) = @items_and_filters.push([item, metadata])

        def prepend(item, metadata) = @items_and_filters.unshift([item, metadata])

        def delete(item, metadata) = @items_and_filters.delete([item, metadata])

        def items_for(metadata)
          return [] if @items_and_filters.empty?

          matching_items(metadata)
        end

        private

        def matching_items(metadata)
          @items_and_filters.filter_map do |item, filters|
            item if filters.empty? || MetadataFilter.apply?(@applies_predicate, filters, metadata)
          end
        end
      end

      # For the configuration: registered once, then looked up for every group and example.
      # Results are remembered by the part of the metadata that any filter mentions.
      class QueryOptimized < UpdateOptimized
        def initialize(applies_predicate)
          super
          forget
        end

        def append(item, metadata)
          super.tap { forget }
        end

        def prepend(item, metadata)
          super.tap { forget }
        end

        def delete(item, metadata)
          super.tap { forget }
        end

        # Whether anything applies whatever the metadata.
        def unconditional? = @items_and_filters.any? { |_item, filters| filters.empty? }

        # False when only unconditional items can match.
        def relevant_to?(example)
          keys.any? { |key| example.tag?(key) }
        end

        def items_for(metadata)
          return [] if @items_and_filters.empty?

          relevant = relevant_part(metadata)
          return @results[relevant] ||= matching_items(relevant) unless relevant.keys.intersect?(dynamic_keys)

          matching_items(relevant) # a proc may answer differently each time
        end

        private

        def forget
          @keys = @dynamic_keys = nil
          @results = {}
        end

        def keys
          @keys ||= @items_and_filters.flat_map { |_item, filters| filters.keys }.uniq
        end

        def dynamic_keys
          @dynamic_keys ||= @items_and_filters.flat_map do |_item, filters|
            filters.filter_map { |key, value| key if value.is_a?(Proc) }
          end.uniq
        end

        def relevant_part(metadata)
          found = metadata.slice(*keys)
          # Groups answer this deprecated key through a default proc, invisible to `slice`.
          if keys.include?(:example_group) && !found.key?(:example_group)
            found[:example_group] = Metadata::LegacyKeys.silence { metadata[:example_group] }
          end
          found
        end
      end
    end
  end
end
