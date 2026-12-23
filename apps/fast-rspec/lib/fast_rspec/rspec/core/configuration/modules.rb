# frozen_string_literal: true

module RSpec
  module Core
    class Configuration
      # Modules mixed into groups and examples, optionally by metadata.
      module Modules
        # @private
        module ExposeCurrentExample; end

        NO_MODULES = [].freeze
        private_constant :NO_MODULES

        def self.included(configuration)
          configuration.class_exec do
            define_reader :shared_context_metadata_behavior
          end
        end

        def include(mod, *filters)
          register_module(mod, filters, @include_modules, :include) { |group| safe_include(mod, group) }
        end

        def extend(mod, *filters)
          register_module(mod, filters, @extend_modules, :extend) { |group| safe_extend(mod, group) }
        end

        def prepend(mod, *filters)
          register_module(mod, filters, @prepend_modules, :prepend) { |group| safe_prepend(mod, group) }
        end

        def include_context(shared_group_name, *filters)
          include(world.shared_example_group_registry.find([:main], shared_group_name), *filters)
        end

        def shared_context_metadata_behavior=(value)
          unless %i[trigger_inclusion apply_to_host_groups].include?(value)
            raise ArgumentError, 'Cannot set `RSpec.configuration.shared_context_metadata_behavior` to ' \
                                 "`#{value.inspect}`. Only `:trigger_inclusion` and `:apply_to_host_groups` are " \
                                 'valid values.'
          end

          @shared_context_metadata_behavior = value
        end

        # Defines a method returning the example, for code written for RSpec 2's `example`.
        def expose_current_running_example_as(method_name)
          ExposeCurrentExample.module_exec do
            extend RSpec::SharedContext

            let(method_name) { |example| example }
          end
          include ExposeCurrentExample
        end

        # @private
        def configure_group(group)
          group.hooks.register_globals(group, hooks)
          metadata = group.own_metadata
          # First, so an included module's hook may call what the group is extended with.
          @extend_modules.items_for(metadata).each { |mod| safe_extend(mod, group) }
          @include_modules.items_for(metadata).each { |mod| safe_include(mod, group) }
          @prepend_modules.items_for(metadata).each { |mod| safe_prepend(mod, group) }
        end

        # @private
        # Applies what matches the example but not its group to the example's singleton class.
        # Returns whether there was anything of the kind, so most examples never get one.
        def configure_example(example)
          modules = modules_for_example(example)
          context_hooks = hooks.context_hooks_for_example?(example)
          return false if modules.empty? && !context_hooks

          singleton = example.example_group_instance.singleton_class
          singleton.hooks.register_global_singleton_context_hooks(example, hooks) if context_hooks
          include_in_singleton(singleton, modules, example.metadata) if modules.any?
          true
        end

        private

        def modules_for_example(example)
          return NO_MODULES unless @include_modules.relevant_to?(example)

          group = example.example_group
          @include_modules.items_for(example.metadata).reject { |mod| group < mod }
        end

        def initialize_modules
          @include_modules = FilterableItemRepository::QueryOptimized.new(:any?)
          @extend_modules = FilterableItemRepository::QueryOptimized.new(:any?)
          @prepend_modules = FilterableItemRepository::QueryOptimized.new(:any?)
          @shared_context_metadata_behavior = :trigger_inclusion
        end

        def include_in_singleton(singleton, modules, metadata)
          singleton.with_replaced_metadata(metadata) do
            modules.each { |mod| safe_include(mod, singleton) }
            MemoizedHelpers.define_helpers_on(singleton)
          end
        end

        def register_module(mod, filters, repository, method_name, &)
          unless mod.is_a?(Module)
            raise TypeError, "`RSpec.configuration.#{method_name}` expects a module but got: #{mod.inspect}"
          end

          metadata = Metadata.build_hash_from(filters, :warn_about_example_group_filtering)
          repository.append(mod, metadata)
          each_existing_matching_group(metadata, &)
        end

        def safe_include(mod, host)
          host.__send__(:include, mod) unless host < mod
        end

        def safe_prepend(mod, host)
          host.__send__(:prepend, mod) unless host < mod
        end

        def safe_extend(mod, host)
          host.extend(mod) unless host.singleton_class < mod
        end

        # Outermost matches only: nested groups inherit from them.
        def each_existing_matching_group(metadata)
          world.traverse_example_group_trees_until do |group|
            applies = metadata.empty? || MetadataFilter.apply?(:any?, metadata, group.own_metadata)
            yield group if applies
            applies
          end
        end
      end
    end
  end
end
