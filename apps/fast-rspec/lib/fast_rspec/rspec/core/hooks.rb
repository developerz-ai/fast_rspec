# frozen_string_literal: true

module RSpec
  module Core
    # The `before`, `after` and `around` DSL, shared by example groups and the configuration.
    #
    # `before` hooks run outermost group first and in the order they were declared; `after`
    # hooks run in exactly the opposite order, which is why `after` prepends.
    module Hooks
      def before(*, &)
        hooks.register(:append, :before, *, &)
      end
      alias append_before before

      def prepend_before(*, &)
        hooks.register(:prepend, :before, *, &)
      end

      def after(*, &)
        hooks.register(:prepend, :after, *, &)
      end
      alias prepend_after after

      def append_after(*, &)
        hooks.register(:append, :after, *, &)
      end

      def around(*, &)
        hooks.register(:prepend, :around, *, &)
      end

      # @private
      def hooks
        @hooks ||= HookCollections.new(self, FilterableItemRepository::UpdateOptimized)
      end

      # A block and the metadata it was registered with.
      Hook = Struct.new(:block, :options)

      class BeforeHook < Hook
        def run(example)
          example.instance_exec(example, &block)
        end
      end

      # A failing `after` hook must not keep the remaining ones from cleaning up.
      class AfterHook < Hook
        def run(example)
          example.instance_exec(example, &block)
        rescue Support::AllExceptionsExceptOnesWeMustNotRescue => e
          example.set_exception(e)
        end
      end

      class AfterContextHook < Hook
        def run(example)
          example.instance_exec(example, &block)
        rescue Support::AllExceptionsExceptOnesWeMustNotRescue => e
          # The group's examples have already been reported.
          RSpec.configuration.reporter.notify_non_example_exception(
            e, 'An error occurred in an `after(:context)` hook.'
          )
        end
      end

      class AroundHook < Hook
        def execute_with(example, procsy)
          example.instance_exec(procsy, &block)
          return if procsy.executed?

          Pending.mark_skipped!(example, "#{hook_description} did not execute the example")
        end

        private

        def hook_description
          "around hook at #{Metadata.relative_path(block.source_location.join(':'))}"
        end
      end

      # The hooks one group (or the configuration) owns, by position and scope.
      class HookCollections
        SCOPES = %i[example context].freeze
        SCOPE_ALIASES = { each: :example, all: :context }.freeze
        KEYS = {
          before: { example: :before_example, context: :before_context },
          after: { example: :after_example, context: :after_context },
          # `around(:context)` was never supported and behaves like `around(:example)`.
          around: { example: :around_example, context: :around_example }
        }.freeze
        HOOK_CLASSES = {
          before_example: BeforeHook, before_context: BeforeHook, around_example: AroundHook,
          after_example: AfterHook, after_context: AfterContextHook
        }.freeze
        NONE = [].freeze

        def initialize(owner, repository_class)
          @owner = owner
          @repository_class = repository_class
          @repositories = {}
          @chains = @chains_generation = nil
        end

        # Copies the configuration's hooks that apply to a new group. Hooks for examples keep
        # their filters, since each example may add metadata of its own.
        def register_globals(host, globals)
          inherited = host.parent_groups
          %i[before after around].each { |position| adopt(host, inherited, globals, position, :example, &:options) }
          %i[before after].each { |position| adopt(host, inherited, globals, position, :context, &:options) }
        end

        # `before(:context, :tag)` also applies to a lone example tagged `:tag`.
        def register_global_singleton_context_hooks(example, globals)
          groups = example.example_group.parent_groups
          %i[before after].each { |position| adopt(example, groups, globals, position, :context) { {} } }
        end

        def register(prepend_or_append, position, *args, &block)
          scope, options = scope_and_options_from(args)
          return warn_about_suite_hook(position) if scope == :suite

          if scope == :context && position == :around
            RSpec.warn_with 'WARNING: `around(:context)` hooks are not supported and behave like `around(:example)`.'
          end

          key = KEYS.fetch(position).fetch(scope)
          hook = HOOK_CLASSES.fetch(key).new(block, options)
          repository(key).__send__(prepend_or_append, hook, options)
        end

        def run(position, scope, example_or_group, &)
          return if RSpec.configuration.dry_run?

          if scope == :context
            return if example_or_group.class.own_metadata[:skip]

            run_owned_hooks_for(position, :context, example_or_group)
          else
            run_example_hooks(position, example_or_group, &)
          end
        end

        def context_hooks? = @repositories.key?(:before_context) || @repositories.key?(:after_context)

        # Whether any context hook matches the example without already applying to its group.
        def context_hooks_for_example?(example)
          return false unless context_hooks?

          %i[before after].any? do |position|
            next unless @repositories[KEYS[position][:context]]&.relevant_to?(example)

            hooks = matching_hooks_for(position, :context, example)
            groups = example.example_group.parent_groups
            (hooks - groups.flat_map { |group| group.hooks.all_hooks_for(position, :context) }).any?
          end
        end

        # Runs the block between the example's `around` hooks.
        def run_around(example, &)
          hooks = chain(:around).to_a(example)
          return yield if hooks.empty?

          hooks.inject(Example::Procsy.new(example, &)) do |inner, hook|
            inner.wrap { hook.execute_with(example, inner) }
          end.call
        end

        def run_before(example)
          chain(:before).each(example) { |hook| hook.run(example) }
        end

        def run_after(example)
          chain(:after).each(example) { |hook| hook.run(example) }
        end

        protected

        def items_for_examples(position)
          @repositories[KEYS[position][:example]]&.items_and_filters || NONE
        end

        def all_hooks_for(position, scope)
          @repositories[KEYS[position][scope]]&.items_and_filters&.map(&:first) || NONE
        end

        def matching_hooks_for(position, scope, example_or_group)
          repository = @repositories[KEYS[position][scope]]
          return NONE unless repository

          # Inside an instance `metadata` could be mistaken for the example's, so groups expose
          # it on the class only.
          source = example_or_group.is_a?(ExampleGroup) ? example_or_group.class : example_or_group
          repository.items_for(source.metadata)
        end

        def run_owned_hooks_for(position, scope, example_or_group)
          matching_hooks_for(position, scope, example_or_group).each { |hook| hook.run(example_or_group) }
        end

        private

        # For changing it.
        def repository(key)
          Chain.hooks_changed! if key.end_with?('example')
          @repositories[key] ||= @repository_class.new(:all?)
        end

        def adopt(host, groups, globals, position, scope)
          hooks = if scope == :example
                    globals.all_hooks_for(position, scope)
                  else
                    globals.matching_hooks_for(position, scope, host)
                  end
          return if hooks.empty?

          hooks -= groups.flat_map { |group| group.hooks.all_hooks_for(position, scope) }
          hooks.each { |hook| repository(KEYS[position][scope]).append(hook, yield(hook)) }
        end

        def run_example_hooks(position, example, &)
          case position
          when :before then run_before(example)
          when :after then run_after(example)
          when :around then run_around(example, &)
          end
        end

        # Kept until a hook for examples is registered anywhere.
        def chain(position)
          unless @chains_generation.equal?(Chain.generation)
            @chains_generation = Chain.generation
            @chains = {}
          end
          @chains[position] ||= begin
            groups = @owner.parent_groups
            groups = groups.reverse if position == :before
            Chain.new(groups.map { |group| group.hooks.items_for_examples(position) }.reject(&:empty?))
          end
        end

        def scope_and_options_from(args)
          return :suite if args.first == :suite

          scope = extract_scope(args)
          [scope, Metadata.build_hash_from(args, :warn_about_example_group_filtering)]
        end

        def extract_scope(args)
          given = args.first
          if SCOPES.include?(given) || SCOPE_ALIASES.key?(given)
            args.shift
            return SCOPE_ALIASES.fetch(given, given)
          end
          return :example if args.none?(Symbol)

          raise ArgumentError, "You must explicitly give a scope (#{SCOPES.join(', ')}) or scope alias " \
                               "(#{SCOPE_ALIASES.keys.join(', ')}) when using symbols as metadata for a hook."
        end

        def warn_about_suite_hook(position)
          RSpec.warn_with "WARNING: `#{position}(:suite)` hooks are only supported on the RSpec configuration " \
                          "object. This `#{position}(:suite)` hook, registered on an example group, will be ignored."
        end
      end
    end
  end
end

require_relative 'hooks/chain'
