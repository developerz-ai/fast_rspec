# frozen_string_literal: true

module FactoryBot
  # Computes attribute values for one run. Each factory gets a subclass with a method per
  # attribute; a value is computed once and overrides are values that are already there.
  class Evaluator
    # Attribute blocks call these names expecting the instance or an attribute, not Kernel.
    private_instance_methods.each { |name| undef_method(name) unless name.match?(/\A__|initialize/) }

    class << self
      attr_writer :attribute_lists

      # One list per ancestor, oldest first.
      def attribute_lists
        return @attribute_lists if @attribute_lists

        superclass.attribute_lists if superclass.respond_to?(:attribute_lists)
      end

      def attribute_list
        AttributeList.new.tap do |all|
          attribute_lists.to_a.each { |list| all.apply_attributes(list) }
        end
      end

      # The block becomes a method of its own: calling it is several times cheaper than
      # instance_exec. Lambdas and unusual arities keep their exact calling convention. The
      # space keeps its name apart from any attribute a factory can declare by calling it.
      def define_attribute(name, block)
        compute = :"__compute #{name}"
        arguments = compile(compute, block)
        define(name) do
          next @cached_attributes[name] if @cached_attributes.key?(name)

          value = arguments ? __send__(compute, self) : __send__(compute)
          ::Kernel.raise SequenceAbuseError if Sequence === value

          @cached_attributes[name] = value
        end
      end

      # A method for an override no attribute declares.
      def define_override(name) = define(name) { @cached_attributes[name] }

      private

      # Returns whether the compiled method takes the evaluator.
      def compile(name, block)
        if block.lambda? || !block.arity.between?(0, 1)
          block = Attribute::Dynamic.new(name, false, block).to_proc
          define(name) { instance_exec(&block) }
          false
        else
          define(name, &block)
          block.arity == 1
        end
      end

      def define(name, &)
        remove_method(name) if method_defined?(name, false)
        define_method(name, &)
      end
    end

    attr_accessor :instance

    def initialize(build_strategy, overrides = {})
      @build_strategy = build_strategy
      @overrides = overrides
      @cached_attributes = overrides
      @instance = nil
    end

    def attribute_lists = self.class.attribute_lists

    def association(factory_name, *traits_and_overrides)
      overrides = Arguments.extract_options!(traits_and_overrides)
      strategy = overrides.fetch(:strategy) { FactoryBot.use_parent_strategy ? @build_strategy.to_sym : :create }
      overrides = overrides.except(:strategy) if overrides.key?(:strategy)

      @build_strategy.association(FactoryRunner.new(factory_name, strategy, traits_and_overrides << overrides))
    end

    def increment_sequence(sequence, scope: self) = sequence.draw(scope)

    def __override_names__ = @overrides.keys

    def method_missing(name, ...)
      if @instance.respond_to?(name)
        @instance.__send__(name, ...)
      else
        SyntaxRunner.new.__send__(name, ...)
      end
    end

    def respond_to_missing?(name, _include_private = false)
      @instance.respond_to?(name) || SyntaxRunner.method_defined?(name)
    end
  end
end
