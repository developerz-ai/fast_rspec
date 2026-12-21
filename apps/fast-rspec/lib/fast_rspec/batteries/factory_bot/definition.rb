# frozen_string_literal: true

module FactoryBot
  # Everything a factory or trait block declared, combined with the traits it uses. Traits
  # apply in order: base traits, the definition itself, then traits named by the caller.
  class Definition
    attr_reader :name, :declarations, :defined_traits, :registered_enums, :uri_manager
    attr_accessor :klass

    def initialize(name, base_traits = [], uri_manager: nil)
      @name = name
      @uri_manager = uri_manager
      @declarations = DeclarationList.new(name)
      @callbacks = []
      @defined_traits = Set.new
      @registered_enums = []
      @base_traits = base_traits
      @implicit_traits = []
      @additional_traits = []
      @resolved_traits = {}
      @enums_expanded = false
    end

    def declare_attribute(...) = declarations.declare_attribute(...)

    def overridable
      declarations.overridable
      self
    end

    def inherit_traits(names) = @implicit_traits += names
    def append_traits(names) = @additional_traits += names
    def register_enum(enum) = @registered_enums << enum
    def defined_traits_names = @defined_traits.map(&:name)

    def define_trait(trait)
      @resolved_traits = {} if @defined_traits.add?(trait)
    end

    def define_constructor(&block) = @constructor = block
    def skip_create = @to_create = ->(_instance) {}
    def add_callback(callback) = @callbacks << callback
    def before(*names, &) = callback(*names.map { |name| "before_#{name}" }, &)
    def after(*names, &) = callback(*names.map { |name| "after_#{name}" }, &)
    def callback(*names, &block) = names.each { |name| add_callback(Callback.new(name, block)) }

    def attributes
      @attributes ||= AttributeList.new.tap do |list|
        combine(:attributes) { declarations.attributes }.each { |attributes| list.apply_attributes(attributes) }
      end
    end

    def to_create(&block)
      return @to_create = block if block

      combine(:to_create) { @to_create }.last
    end

    def constructor = combine(:constructor) { @constructor }.last
    def callbacks = combine(:callbacks) { @callbacks }.flatten

    # Resolves bare words into attributes or traits and makes this definition's traits visible
    # to the traits it uses, so they can refer to each other.
    def compile(klass = nil)
      return if @compiled

      expand_enums(klass) if klass
      declarations.attributes
      self.klass ||= klass
      share_defined_traits unless defined_traits.empty?
      @compiled = true
      Instrumentation.compiled(self, klass)
    end

    # Forgets what `compile` worked out; the next use starts from the declarations again.
    def recompile
      declarations.recompile
      @implicit_traits = []
      forget_resolved
    end

    private

    def initialize_copy(source)
      super
      forget_resolved
    end

    def forget_resolved
      @attributes = nil
      @compiled = false
      @resolved_traits = {}
    end

    def combine(part)
      compile
      [*base_traits.map(&part), yield, *additional_traits.map(&part)].compact
    end

    def share_defined_traits
      users = base_traits + additional_traits
      defined_traits.each do |trait|
        trait.klass ||= klass
        users.each { |user| user.define_trait(trait) }
      end
    end

    def base_traits
      (@base_traits + @implicit_traits).map { |name| resolve_trait(name) }
    rescue KeyError => e
      message = "#{e.message} referenced within \"#{name}\" definition"
      raise KeyError.new(message, key: e.key, receiver: e.receiver), cause: e.cause
    end

    def additional_traits = @additional_traits.map { |name| resolve_trait(name) }

    # A global trait is copied per definition: compiling binds it to this definition's traits
    # and class, and sharing that would make results depend on which factory ran first.
    def resolve_trait(name)
      @resolved_traits[name.to_s] ||=
        defined_traits.find { |trait| trait.name == name.to_s } ||
        Internal.trait_by_name(name, klass).clone.tap { |trait| trait.klass = klass }
    end

    def expand_enums(klass)
      return if @enums_expanded

      if FactoryBot.automatically_define_enum_traits && klass.respond_to?(:defined_enums)
        klass.defined_enums.each_key { |name| register_enum(Enum.new(name)) }
      end
      registered_enums.each { |enum| enum.build_traits(klass).each { |trait| define_trait(trait) } }
      @enums_expanded = true
    end
  end
end
