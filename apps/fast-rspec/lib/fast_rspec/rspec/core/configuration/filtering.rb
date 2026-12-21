# frozen_string_literal: true

module RSpec
  module Core
    class Configuration
      # Selecting examples by metadata, and new names for the DSL methods.
      module Filtering
        def self.included(configuration)
          configuration.class_exec do
            add_setting :run_all_when_everything_filtered
            # The static one remembers only what files configured, for `RSpec.clear_examples`.
            attr_accessor :filter_manager, :static_config_filter_manager
          end
        end

        def filter_run_including(*args)
          include_filters(metadata_from(args))
        end
        alias filter_run filter_run_including

        def filter_run_when_matching(*args)
          when_first_matching_example_defined(*args) { filter_run(*args) }
        end

        def filter_run_excluding(*args)
          filters = metadata_from(args)
          filter_manager.exclude_with_low_priority(filters)
          static_config_filter_manager.exclude_with_low_priority(Metadata.deep_hash_dup(filters))
        end

        def inclusion_filter = filter_manager.inclusions
        alias filter inclusion_filter

        def inclusion_filter=(filter)
          filter_manager.include_only(metadata_from([filter]))
        end
        alias filter= inclusion_filter=

        def exclusion_filter = filter_manager.exclusions

        def exclusion_filter=(filter)
          filter_manager.exclude_only(metadata_from([filter]))
        end

        def full_description = filter.fetch(:full_description, nil)

        # @private
        def full_description=(description)
          filter_run full_description: Regexp.union(Array(description).map { |source| Regexp.new(source) })
        end

        # @private
        def reset_filters
          self.filter_manager = FilterManager.new
          filter_manager.include_only(Metadata.deep_hash_dup(static_config_filter_manager.inclusions.rules))
          filter_manager.exclude_only(Metadata.deep_hash_dup(static_config_filter_manager.exclusions.rules))
        end

        def alias_example_to(name, *args)
          ExampleGroup.define_example_method(name, Metadata.build_hash_from(args))
        end

        def alias_example_group_to(new_name, *args)
          ExampleGroup.define_example_group_method(new_name, Metadata.build_hash_from(args))
        end

        def alias_it_behaves_like_to(new_name, report_label = '')
          ExampleGroup.define_nested_shared_group_method(new_name, report_label)
        end
        alias alias_it_should_behave_like_to alias_it_behaves_like_to

        private

        def initialize_filtering
          @filter_manager = FilterManager.new
          @static_config_filter_manager = FilterManager.new
        end

        def include_filters(filters)
          filter_manager.include_with_low_priority(filters)
          static_config_filter_manager.include_with_low_priority(Metadata.deep_hash_dup(filters))
        end

        def metadata_from(args) = Metadata.build_hash_from(args, :warn_about_example_group_filtering)
      end
    end
  end
end
