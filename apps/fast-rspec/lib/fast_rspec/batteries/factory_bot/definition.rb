# frozen_string_literal: true

module FactoryBot
  # Everything a factory or trait block declared, combined with the traits it uses. Traits
  # apply in order: base traits, the definition itself, then traits named by the caller.
  class Definition
    attr_reader :name, :declarations, :defined_traits, :registered_enums, :uri_manager
    attr_accessor :klass

    def initialize(name, base_traits = [], uri_manager: nil, automatically_define_enum_traits: nil)
      @name = name
      @uri_manager = uri_manager
      @automatically_define_enum_traits = automatically_define_enum_traits
      @declarations = DeclarationList.new(name)
      @callbacks = []
      @defined_traits = Set.new
      @automatic_enum_traits = Set.new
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

    # Its own setting, its parent's, or nil for FactoryBot's.
    attr_reader :automatically_define_enum_traits

    def inherit_enum_setting(parent)
      return unless @automatically_define_enum_traits.nil?

      @automatically_define_enum_traits = parent.automatically_define_enum_traits
    end

    def inherit_traits(names) = @implicit_traits += names
    def append_traits(names) = @additional_traits += names
    def register_enum(enum) = @registered_enums << enum
    def defined_traits_names = @defined_traits.map(&:name)
    def inherited_traits(automatic: true) = automatic ? defined_traits : defined_traits - @automatic_enum_traits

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

      Instrumentation.compile(self) do
        expand_enums(klass) if klass
        declarations.attributes
        self.klass ||= klass
        share_defined_traits unless defined_traits.empty?
        @compiled = true
      end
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

    def base_traits = resolve_traits(@base_traits + @implicit_traits)
    def additional_traits = resolve_traits(@additional_traits)

    def resolve_traits(names)
      names.map { |name| resolve_trait(name) }
    rescue KeyError => e
      raise unknown_trait(e), cause: e.cause
    end

    # did_you_mean takes its suggestions from the keys of the receiver.
    def unknown_trait(error)
      known = (defined_traits_names + Internal.traits.map(&:name)).uniq.sort
      list = known.empty? ? 'No registered traits' : "Registered traits: #{known.map(&:to_sym).inspect}"
      KeyError.new("#{error.message}. #{list}. Referenced within \"#{name}\" definition",
                   key: error.key, receiver: known.to_h { |trait| [trait, nil] })
    end

    # A global trait is copied per definition: compiling binds it to this definition's traits
    # and class, and sharing that would make results depend on which factory ran first.
    def resolve_trait(name)
      @resolved_traits[name.to_s] ||=
        defined_traits.find { |trait| trait.name == name.to_s } ||
        Internal.trait_by_name(name, klass).clone.tap { |trait| trait.klass = klass }
    end

    def expand_enums(klass)
      return if @enums_expanded

      automatic = @automatically_define_enum_traits
      automatic = FactoryBot.automatically_define_enum_traits if automatic.nil?
      if automatic && klass.respond_to?(:defined_enums)
        klass.defined_enums.each_key do |name|
          Enum.new(name).build_traits(klass).each do |trait|
            @automatic_enum_traits << trait
            define_trait(trait)
          end
        end
      end
      registered_enums.each { |enum| enum.build_traits(klass).each { |trait| define_trait(trait) } }
      @enums_expanded = true
    end
  end
end
