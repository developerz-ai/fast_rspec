# frozen_string_literal: true

module RSpec
  module Core
    # Every group and example carries a metadata Hash: the user's tags plus the computed keys
    # below. A nested group starts from a copy of its parent's, an example from its group's.
    module Metadata
      RESERVED_KEYS = %i[
        description description_args described_class example_group parent_example_group
        execution_result last_run_status file_path absolute_file_path rerun_file_path
        full_description line_number location scoped_id block shared_group_inclusion_backtrace
      ].freeze

      CALLER_LINE = /(.+?):(\d+)(?:|:\d+)/

      class << self
        def relative_path_regex
          @relative_path_regex ||= %r{(\A|\s)#{File.expand_path('.')}(/|\s|\Z)}
        end

        def relative_path(line)
          line = line.sub(relative_path_regex, '\\1.\\2')
          line unless line == '-e:1'
        rescue SecurityError
          nil
        end

        # Yields the given hash, then those of each enclosing group, innermost first.
        def ascending(metadata)
          yield metadata
          group = metadata.fetch(:example_group) { metadata[:parent_example_group] }
          while group
            yield group
            group = group[:parent_example_group]
          end
        end

        def ascend(metadata)
          enum_for(:ascending, metadata)
        end

        # Splits `"desc", :tag, key: 1` style arguments: symbols become `tag: true`.
        def build_hash_from(args, warn_about_example_group_filtering = nil)
          hash = args.last.is_a?(Hash) ? args.pop : {}
          hash[args.pop] = true while args.last.is_a?(Symbol)

          if warn_about_example_group_filtering && hash.key?(:example_group)
            RSpec.deprecate('Filtering by an `:example_group` subhash', replacement: 'the subhash to filter directly')
          end

          hash
        end

        def deep_hash_dup(object)
          case object
          when Hash then object.transform_values { |value| deep_hash_dup(value) }
          when Array then object.dup
          else object
          end
        end

        def id_from(metadata)
          "#{metadata[:rerun_file_path]}[#{metadata[:scoped_id]}]"
        end

        def location_tuple_from(metadata)
          [metadata[:absolute_file_path], metadata[:line_number]]
        end
      end
    end
  end
end

require_relative 'metadata/hash_imitatable'
require_relative 'metadata/legacy_keys'
require_relative 'metadata/builder'
