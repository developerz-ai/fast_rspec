# frozen_string_literal: true

module VCR
  module VariableArgsBlockCaller
    # User blocks may take fewer arguments than there are, lambdas included.
    def call_block(block, *args)
      args = args.first(block.arity) if block.arity >= 0
      block.call(*args)
    end
  end

  # Named lists of blocks, each with filters that all have to agree before it is called.
  module Hooks
    include VariableArgsBlockCaller

    FilteredHook = Struct.new(:hook, :filters) do
      include VariableArgsBlockCaller

      def conditionally_invoke(*args)
        call_block(hook, *args) if Array(filters).all? { |filter| call_block(filter.to_proc, *args) }
      end
    end

    module ClassMethods
      # In a module of its own, so the class can override the method and call `super`.
      def define_hook(hook_type, prepend = false) # rubocop:disable Style/OptionalBooleanParameter -- upstream's signature
        placement = prepend ? :unshift : :push
        self::DefinedHooks.define_method(hook_type) do |*filters, &hook|
          hooks[hook_type].public_send(placement, FilteredHook.new(hook, filters))
        end
      end
    end

    def self.included(klass)
      super
      klass.extend(ClassMethods)
      klass.include(klass.const_set(:DefinedHooks, Module.new))
    end

    def hooks = @hooks ||= Hash.new { |hooks, hook_type| hooks[hook_type] = [] }

    def invoke_hook(hook_type, *args) = hooks[hook_type].map { |hook| hook.conditionally_invoke(*args) }

    def has_hooks_for?(hook_type) = hooks[hook_type].any?

    def clear_hooks = hooks.clear
  end
end
