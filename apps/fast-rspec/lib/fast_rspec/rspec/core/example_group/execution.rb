# frozen_string_literal: true

module RSpec
  module Core
    class ExampleGroup
      # Running a group: context hooks, its own examples, then its nested groups.
      module Execution
        def run(reporter = NullReporter)
          return if RSpec.world.wants_to_quit

          reporter.example_group_started(self)
          begin
            run_context(reporter, descendant_filtered_examples.any?)
          ensure
            reporter.example_group_finished(self)
          end
        end

        # @private
        def run_examples(reporter, examples = ordered_examples)
          world = RSpec.world
          passed = true
          examples.each do |example|
            break passed = false if world.wants_to_quit

            next if run_example(example, reporter)

            passed = false
            world.wants_to_quit = true if reporter.fail_fast_limit_met?
          end
          passed
        end

        # @private
        def ordered_examples = ordering_strategy.order(filtered_examples)

        # @private
        # Instance variables set by `before(:context)`, copied to every example of the group.
        def before_context_ivars = @before_context_ivars ||= {}

        def currently_executing_a_context_hook? = @currently_executing_a_context_hook ? true : false

        # @private
        def run_before_context_hooks(instance)
          set_ivars(instance, superclass.before_context_ivars)
          executing_context_hooks(MemoizedHelpers::ContextHookMemoized::Before, instance) do
            hooks.run(:before, :context, instance)
          end
        ensure
          (instance.instance_variables - INTERNAL_INSTANCE_VARIABLES).each do |name|
            before_context_ivars[name] = instance.instance_variable_get(name)
          end
        end

        # @private
        def run_after_context_hooks(instance)
          set_ivars(instance, before_context_ivars)
          executing_context_hooks(MemoizedHelpers::ContextHookMemoized::After, instance) do
            hooks.run(:after, :context, instance)
          end
        ensure
          before_context_ivars.clear
        end

        # @private
        def ordering_strategy
          order = own_metadata.fetch(:order, :global)
          registry = RSpec.configuration.ordering_registry
          registry.fetch(order) do
            warn <<~WARNING
              WARNING: Ignoring unknown ordering specified using `:order => #{order.inspect}` metadata.
                       Falling back to configured global ordering.
                       Unrecognized ordering specified at: #{location}
            WARNING
            registry.fetch(:global)
          end
        end

        # @private
        # Reports every example without running it, when a context hook skipped or failed.
        def for_filtered_examples(reporter, &block)
          filtered_examples.each(&block)
          children.each do |child|
            reporter.example_group_started(child)
            child.for_filtered_examples(reporter, &block)
            reporter.example_group_finished(child)
          end
          false
        end

        # @private
        def set_ivars(instance, ivars)
          ivars.each { |name, value| instance.instance_variable_set(name, value) }
        end

        private

        def run_context(reporter, any_examples)
          RSpec.current_scope = :before_context_hook
          run_before_context_hooks(new('before(:context) hook')) if any_examples
          own_passed = run_examples(reporter)
          ordering_strategy.order(children).map { |child| child.run(reporter) }.all? && own_passed
        rescue Pending::SkipDeclaredInExample => e
          for_filtered_examples(reporter) { |example| example.skip_with_exception(reporter, e) }
          true
        rescue Support::AllExceptionsExceptOnesWeMustNotRescue => e
          for_filtered_examples(reporter) { |example| example.fail_with_exception(reporter, e) }
          RSpec.world.wants_to_quit = true if reporter.fail_fast_limit_met?
          false
        ensure
          RSpec.current_scope = :after_context_hook
          run_after_context_hooks(new('after(:context) hook')) if any_examples
        end

        def run_example(example, reporter)
          instance = new(ExampleGroup::IN_EXAMPLE)
          instance.instance_variable_set(:@__example, example)
          set_ivars(instance, before_context_ivars) unless before_context_ivars.empty?
          example.run(instance, reporter)
        end

        def executing_context_hooks(memoized, instance, &)
          @currently_executing_a_context_hook = true
          memoized.isolate_for_context_hook(instance, &)
        ensure
          @currently_executing_a_context_hook = false
        end
      end
    end
  end
end
