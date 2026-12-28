# frozen_string_literal: true

module RSpec
  module Core
    class Configuration
      # Hooks for the whole suite, and hooks that every matching group gets.
      module HookRegistration
        SUITE_HOOKS = {
          before: %i[@before_suite_hooks push], prepend_before: %i[@before_suite_hooks unshift],
          after: %i[@after_suite_hooks unshift], append_after: %i[@after_suite_hooks push]
        }.freeze
        OURS = "#{File.expand_path('../../..', __dir__)}/".freeze
        private_constant :SUITE_HOOKS, :OURS

        SUITE_HOOKS.each do |name, (list, position)|
          hook_class = name.end_with?('before') ? Hooks::BeforeHook : Hooks::AfterHook

          define_method(name) do |scope = nil, *metadata, &block|
            if scope == :suite
              warn_about_suite_metadata(metadata) unless metadata.empty?
              next instance_variable_get(list).__send__(position, hook_class.new(block, {}))
            end

            each_existing_group_for_hook(scope, metadata) { |group| group.__send__(name, scope, *metadata, &block) }
            super(scope, *metadata, &block)
          end
        end
        alias append_before before
        alias prepend_after after

        def around(scope = nil, *metadata, &block)
          each_existing_group_for_hook(scope, metadata) { |group| group.around(scope, *metadata, &block) }
          super
        end

        # @private
        def hooks
          @hooks ||= Hooks::HookCollections.new(self, FilterableItemRepository::QueryOptimized)
        end

        # @private
        def with_suite_hooks
          return yield if dry_run?

          begin
            run_before_suite_hooks
            yield
          ensure
            run_after_suite_hooks
          end
        end

        # @private
        def run_before_suite_hooks
          RSpec.current_scope = :before_suite_hook
          run_suite_hooks('a `before(:suite)` hook', @before_suite_hooks, stop_on_error: true)
        end

        # Whether the project has any, that is. Ours, for WebMock, change nothing outside of their process.
        # @private
        def after_suite_hooks?
          @after_suite_hooks.any? { |hook| !hook.block.source_location&.first.to_s.start_with?(OURS) }
        end

        # @private
        def run_after_suite_hooks
          RSpec.current_scope = :after_suite_hook
          run_suite_hooks('an `after(:suite)` hook', @after_suite_hooks)
          RSpec.current_scope = :suite
        end

        def on_example_group_definition(&block)
          on_example_group_definition_callbacks << block
        end

        # @private
        def on_example_group_definition_callbacks
          @on_example_group_definition_callbacks ||= []
        end

        private

        def initialize_hooks
          @before_suite_hooks = []
          @after_suite_hooks = []

          around(:example, aggregate_failures: true) do |example|
            aggregate_failures(nil, hide_backtrace: true, &example)
          rescue Support::AllExceptionsExceptOnesWeMustNotRescue => e
            example.example.set_aggregate_failures_exception(e)
          end
        end

        def run_suite_hooks(description, hooks, stop_on_error: false)
          return if hooks.empty?

          context = SuiteHookContext.new(description, reporter)
          hooks.each do |hook|
            hook.run(context)
          rescue Support::AllExceptionsExceptOnesWeMustNotRescue => e
            context.set_exception(e)
            break if stop_on_error
          end
        end

        def each_existing_group_for_hook(scope, metadata, &)
          return world.example_groups.each(&) if [nil, :example, :each].include?(scope)

          each_existing_matching_group(Metadata.build_hash_from(metadata.dup), &)
        end

        def warn_about_suite_metadata(metadata)
          RSpec.warn_with 'WARNING: `:suite` hooks do not support metadata since they apply to the suite as a whole ' \
                          'rather than any individual example or example group that has metadata. ' \
                          "The metadata you have provided (#{metadata.inspect}) will be ignored."
        end
      end
    end
  end
end
