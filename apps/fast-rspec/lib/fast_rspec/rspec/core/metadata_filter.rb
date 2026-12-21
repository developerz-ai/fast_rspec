# frozen_string_literal: true

module RSpec
  module Core
    # Decides whether filters such as `slow: true` or `type: /model/` match a metadata hash.
    module MetadataFilter
      class << self
        # `predicate` is :any? or :all?
        def apply?(predicate, filters, metadata)
          filters.__send__(predicate) { |key, value| filter_applies?(key, value, metadata) }
        end

        def filter_applies?(key, filter_value, metadata)
          case key
          when :locations then location_filter_applies?(filter_value, metadata)
          when :ids then id_filter_applies?(filter_value, metadata)
          else value_applies?(key, filter_value, metadata)
          end
        end

        def silence_metadata_example_group_deprecations(&)
          Metadata::LegacyKeys.silence(&)
        end

        private

        def value_applies?(key, filter_value, metadata)
          return nested_filters_apply?(key, filter_value, metadata) if filter_value.is_a?(Hash)
          return false unless metadata.key?(key)

          value = metadata[key]
          return true if filter_value == true && value
          return proc_applies?(filter_value, value, metadata) if filter_value.is_a?(Proc)
          # Roles are swapped, so that the listed values may themselves be patterns.
          return value.any? { |element| filter_applies?(key, element, key => filter_value) } if value.is_a?(Array)

          filter_value === value || filter_value.to_s == value.to_s # rubocop:disable Style/CaseEquality -- user filters
        end

        def nested_filters_apply?(key, filters, metadata)
          nested = silence_metadata_example_group_deprecations { metadata[key] }
          return false unless nested.is_a?(Hash) || nested.is_a?(HashImitatable)

          filters.all? { |nested_key, value| filter_applies?(nested_key, value, nested) }
        end

        def proc_applies?(filter, value, metadata)
          silence_metadata_example_group_deprecations do
            case filter.arity
            when 0 then filter.call
            when 2 then filter.call(value, metadata)
            else filter.call(value)
            end
          end
        end

        # Selecting a group selects everything nested in it, hence the ascent.
        def id_filter_applies?(scoped_ids_by_path, metadata)
          scoped_ids = scoped_ids_by_path.fetch(metadata[:rerun_file_path]) { return false }
          Metadata.ascend(metadata).any? { |hash| scoped_ids.include?(hash[:scoped_id]) }
        end

        def location_filter_applies?(lines_by_path, metadata)
          Metadata.ascend(metadata).any? do |hash|
            file_path, line = Metadata.location_tuple_from(hash)
            lines = lines_by_path.fetch(file_path, nil)
            lines&.any? { |requested| RSpec.world.preceding_declaration_line(file_path, requested) == line }
          end
        end
      end
    end
  end
end

require_relative 'filterable_item_repository'
