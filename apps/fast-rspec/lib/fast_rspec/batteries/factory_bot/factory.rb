# frozen_string_literal: true

require 'monitor'

module FactoryBot
  # A named recipe for instances of a class. Compiled on first use, because parents, traits
  # and classes may be defined after it.
  class Factory
    OPTIONS = %i[class parent aliases traits automatically_define_enum_traits].freeze
    # Compiling reaches into parents and shared traits, so one lock covers all factories. It is
    # reentrant: resolving a class may load code that uses factories.
    COMPILE_LOCK = Monitor.new
    private_constant :OPTIONS, :COMPILE_LOCK

    attr_reader :name, :definition

    def initialize(name, options = {})
      reject_unknown(options)
      enum_traits = options[:automatically_define_enum_traits]
      unless [true, false, nil].include?(enum_traits)
        raise ArgumentError, 'automatically_define_enum_traits must be true or false'
      end

      @name = name.respond_to?(:to_sym) ? name.to_sym : Naming.underscore(name.to_s).to_sym
      @parent_name = options[:parent]
      @aliases = options[:aliases] || []
      @class_name = options[:class]
      @definition = Definition.new(@name, options[:traits] || [], uri_manager: UriManager.new(names),
                                                                  automatically_define_enum_traits: enum_traits)
      @variants = {}
    end

    def names = [name, *@aliases]
    def human_names = names.map { |name| Naming.humanize(name) }

    def build_class
      @build_class ||= class_name.is_a?(Class) ? class_name : Naming.constantize(class_name)
    end

    def compile
      @compiled || COMPILE_LOCK.synchronize { @compiled ||= build_compiled }
    end

    def run(build_strategy, overrides)
      strategy = Strategy.lookup_strategy(build_strategy).new
      evaluation = Evaluation.new(compile, strategy, Arguments.symbolize_keys(overrides))
      evaluation.notify(:before_all, nil)
      instance = strategy.result(evaluation)
      yield instance if block_given?
      evaluation.notify(:after_all, instance)
      instance
    end

    # This factory plus traits named by the caller. Kept, so `create(:user, :admin)` compiles once.
    def with_traits(traits)
      key = traits.map { |trait| trait.is_a?(Symbol) ? trait.name : trait.to_s }
      @variants[key] || COMPILE_LOCK.synchronize { @variants[key] || add_variant(key, traits) }
    end

    # Drops everything compiled, because this factory or one of its ancestors was modified.
    def recompile
      COMPILE_LOCK.synchronize do
        definition.recompile
        @variants = {}
        @compiled = nil
      end
    end

    def associations = compile.attribute_list.associations

    def defined_traits = definition.defined_traits
    def defined_traits_names = definition.defined_traits_names
    def define_trait(trait) = definition.define_trait(trait)
    def declare_attribute(declaration) = definition.declare_attribute(declaration)

    protected

    def class_name = @class_name || parent.class_name || name

    private

    def initialize_copy(source)
      super
      @definition = definition.clone
      @compiled = nil
      @variants = {}
    end

    def parent = @parent_name ? Internal.factory_by_name(@parent_name) : NullFactory.new

    def build_compiled
      compiled_parent = parent.compile
      inherit_parent_traits
      definition.inherit_enum_setting(parent.definition)
      definition.compile(build_class)
      CompiledFactory.new(definition, build_class, compiled_parent)
    end

    def inherit_parent_traits
      skip_enums = definition.automatically_define_enum_traits == false &&
                   parent.definition.automatically_define_enum_traits != false
      parent.defined_traits.each do |trait|
        next if skip_enums && parent.definition.registered_enums.any? do |enum|
          enum.build_traits(build_class).any? { |generated| generated.name == trait.name }
        end

        define_trait(trait.clone) unless defined_traits_names.include?(trait.name)
      end
    end

    # Copy-on-write. It compiles when it runs, so that a trait that is not there is a failure of the run,
    # as those who listen to `factory_bot.run_factory` get to hear.
    def add_variant(key, traits)
      variant = clone
      variant.definition.append_traits(traits)
      @variants = @variants.merge(key => variant)
      variant
    end

    def reject_unknown(options)
      options.each_key do |key|
        next if OPTIONS.include?(key)

        raise ArgumentError, "Unknown key: #{key.inspect}. Valid keys are: #{OPTIONS.map(&:inspect).join(', ')}"
      end
    end
  end
end
