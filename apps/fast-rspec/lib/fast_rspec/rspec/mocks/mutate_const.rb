# frozen_string_literal: true

require 'fast_rspec/rspec/support/recursive_const_methods'

module RSpec
  module Mocks
    # Describes a constant that was, or could be, stubbed or hidden.
    class Constant
      extend Support::RecursiveConstMethods

      attr_reader :name
      attr_accessor :original_value
      attr_writer :previously_defined, :stubbed, :hidden, :valid_name

      # As it was before any mutation in this example.
      def self.original(name)
        mutator = Mocks.space.constant_mutator_for(name)
        mutator ? mutator.to_constant : unmutated(name)
      end

      def self.unmutated(name)
        defined = recursive_const_defined?(name)
        new(name) do |constant|
          constant.previously_defined = !!defined
          constant.original_value = defined.first if defined
        end
      rescue NameError
        new(name) { |constant| constant.valid_name = false }
      end

      def initialize(name)
        @name = name
        @previously_defined = @stubbed = @hidden = false
        @valid_name = true
        yield self if block_given?
      end

      def previously_defined? = @previously_defined
      def stubbed? = @stubbed
      def hidden? = @hidden
      def mutated? = @stubbed || @hidden
      def valid_name? = @valid_name

      def to_s = "#<#{self.class.name} #{name}>"
      alias inspect to_s
    end

    # Behind `stub_const` and `hide_const`.
    class ConstantMutator
      extend Support::RecursiveConstMethods

      def self.stub(constant_name, value, options = {})
        unless String === constant_name
          raise ArgumentError, "`stub_const` requires a String, but you provided a #{constant_name.class.name}"
        end

        WorkerState.current.claim
        defined = recursive_const_defined?(constant_name) do |parent, name|
          raise "Cannot stub constant #{name} on #{parent} since #{parent} is not a module."
        end
        type = defined ? DefinedConstantReplacer : UndefinedConstantSetter
        mutate(type.new(constant_name, value, options[:transfer_nested_constants]))
        value
      end

      def self.hide(constant_name)
        WorkerState.current.claim
        mutate(ConstantHider.new(constant_name))
        nil
      end

      # Registered first: a mutation that fails halfway is still undone.
      def self.mutate(mutator)
        Mocks.space.register_constant_mutator(mutator)
        mutator.mutate
      end

      # One change to one constant, and how to undo it.
      class BaseMutator
        include Support::RecursiveConstMethods

        attr_reader :original_value, :full_constant_name

        def initialize(full_constant_name, mutated_value = nil, transfer_nested_constants = nil)
          @full_constant_name = normalize_const_name(full_constant_name)
          @mutated_value = mutated_value
          @transfer_nested_constants = transfer_nested_constants
          *@context_parts, @const_name = @full_constant_name.split('::')
          @reset_performed = false
        end

        def idempotently_reset
          reset unless @reset_performed
          @reset_performed = true
        end

        private

        def describe_constant(stubbed: false, hidden: false, previously_defined: true)
          Constant.new(full_constant_name) do |constant|
            constant.original_value = original_value
            constant.stubbed = stubbed
            constant.hidden = hidden
            constant.previously_defined = previously_defined
          end
        end

        def remove_const(mod, name) = mod.__send__(:remove_const, name)

        def take_original
          @context = recursive_const_get(@context_parts.join('::'))
          @original_value = get_const_defined_on(@context, @const_name)
          @original_location = @context.const_source_location(@const_name, false)
        end

        # Module#const_source_location then still tells where it was written. A module that has replaced
        # `module_eval` or `const_set` is asked all the same, as by upstream.
        def restore_original
          file, line = @original_location
          return @context.const_set(@const_name, original_value) unless file

          # rubocop:disable-next Style/EvalWithLocation -- the original's place is the point
          @context.module_eval('->(name, value) { const_set(name, value) }', file, line)
                  .call(@const_name, original_value)
        end
      end

      class ConstantHider < BaseMutator
        def mutate
          return unless (@defined = recursive_const_defined?(full_constant_name))

          take_original
          remove_const(@context, @const_name)
        end

        def to_constant
          @defined ? describe_constant(hidden: true) : Constant.unmutated(full_constant_name)
        end

        def reset
          restore_original if @defined
        end
      end

      class DefinedConstantReplacer < BaseMutator
        def mutate
          @transferred = []
          take_original
          @transferred = constants_to_transfer
          remove_const(@context, @const_name)
          @context.const_set(@const_name, @mutated_value)
          @transferred.each { |name| @mutated_value.const_set(name, get_const_defined_on(original_value, name)) }
        end

        def to_constant = describe_constant(stubbed: true)

        def reset
          @transferred.each { |name| remove_const(@mutated_value, name) }
          remove_const(@context, @const_name)
          restore_original
        end

        private

        def constants_to_transfer
          return [] unless transfer?

          ensure_has_constants(original_value, 'the original value')
          ensure_has_constants(@mutated_value, 'the stubbed value')
          available = constants_defined_on(original_value)
          return available unless Array === @transfer_nested_constants

          ensure_defined(@transfer_nested_constants, available)
          @transfer_nested_constants
        end

        # As asked for this constant, or by default where it can be done at all.
        def transfer?
          @transfer_nested_constants ||
            (Mocks.configuration.transfer_nested_constants? &&
             original_value.respond_to?(:constants) && @mutated_value.respond_to?(:constants))
        end

        def ensure_has_constants(value, description)
          return if value.respond_to?(:constants)

          raise ArgumentError, "Cannot transfer nested constants for #{full_constant_name} " \
                               "since #{description} is not a class or module and only classes " \
                               'and modules support nested constants.'
        end

        def ensure_defined(wanted, available)
          missing = wanted - available
          return if missing.empty?

          raise ArgumentError, "Cannot transfer nested constant(s) #{missing.join(' and ')} " \
                               "for #{full_constant_name} since they are not defined. Did you mean " \
                               "#{(available - wanted).join(' or ')}?"
        end
      end

      class UndefinedConstantSetter < BaseMutator
        # Modules that are missing on the way are stubbed as well.
        def mutate
          @parent = @context_parts.reduce(Object) do |mod, name|
            if const_defined_on?(mod, name)
              get_const_defined_on(mod, name)
            else
              ConstantMutator.stub("#{"#{mod.name}::" unless mod == Object}#{name}", Module.new)
            end
          end
          @parent.const_set(@const_name, @mutated_value)
        end

        def to_constant = describe_constant(stubbed: true, previously_defined: false)

        def reset
          remove_const(@parent, @const_name)
        end
      end
    end
  end
end
