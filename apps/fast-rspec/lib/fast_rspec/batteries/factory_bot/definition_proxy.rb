# frozen_string_literal: true

module FactoryBot
  # `self` inside factory and trait blocks. Any name can be an attribute, so it starts from
  # BasicObject: methods other libraries add to Object can never shadow one.
  class DefinitionProxy < ::BasicObject
    %i[raise caller send object_id nil? extend method block_given?].each do |name|
      define_method(name, ::Kernel.instance_method(name))
    end

    attr_reader :child_factories

    def initialize(definition, ignore = false) # rubocop:disable Style/OptionalBooleanParameter -- upstream signature
      @definition = definition
      @ignore = ignore
      @child_factories = []
    end

    def singleton_method_added(name) # rubocop:disable Lint/MissingSuper -- always raises
      raise MethodDefinitionError, "Defining methods in blocks (trait or factory) is not supported (#{name})"
    end

    def add_attribute(name, &block)
      @definition.declare_attribute(Declaration::Dynamic.new(name, @ignore, block))
    end

    def transient(&) = DefinitionProxy.new(@definition, true).instance_eval(&)

    def method_missing(name, *args, &block) # rubocop:disable Style/MissingRespondToMissing -- every name is an attribute
      options = args.first
      if options.nil? then __declare__(name, block)
      elsif options.respond_to?(:has_key?) && options.has_key?(:factory) # rubocop:disable Style/PreferredHashMethods -- duck type
        association(name, options, &block)
      else
        raise ::NoMethodError, <<~MSG
          undefined method '#{name}' in '#{@definition.name}' factory
          Did you mean? '#{name} { #{options.inspect} }'
        MSG
      end
    end

    # A trait block runs again whenever the trait is inherited; its sequence must not restart.
    def sequence(name, *args, &)
      options = Arguments.extract_options!(args).merge(uri_paths: @definition.uri_manager.to_a)
      sequence = Sequence.new(name, *args, options, &)
      sequence = Sequence.find_by_uri(sequence.uri_manager.first) || Internal.register_inline_sequence(sequence)
      add_attribute(name) { increment_sequence(sequence) }
    end

    def association(name, *options, &block)
      if block
        raise AssociationDefinitionError,
              "Unexpected block passed to '#{name}' association in '#{@definition.name}' factory"
      end

      @definition.declare_attribute(Declaration::Association.new(name, *options))
    end

    def factory(name, options = {}, &block) = child_factories << [name, options, block]

    def trait(name, &)
      @definition.define_trait(Trait.new(name, uri_paths: @definition.uri_manager.to_a, &))
    end

    def traits_for_enum(attribute_name, values = nil)
      @definition.register_enum(Enum.new(attribute_name, values))
    end

    def before(...) = @definition.before(...)
    def after(...) = @definition.after(...)
    def callback(...) = @definition.callback(...)
    def to_create(&) = @definition.to_create(&)
    def skip_create = @definition.skip_create
    def initialize_with(&) = @definition.define_constructor(&)

    private

    def __declare__(name, block)
      return add_attribute(name, &block) if block

      @definition.declare_attribute(Declaration::Implicit.new(name, @definition, @ignore))
    end
  end
end
