# frozen_string_literal: true

module FactoryBot
  # A compiled factory: everything a run needs, resolved once. Behavior no factory in the
  # chain defines is read from the configuration at run time, where it may still change.
  class CompiledFactory
    NO_CALLBACKS = [].freeze

    attr_reader :build_class, :evaluator_class, :attribute_list

    def initialize(definition, build_class, parent)
      @build_class = build_class
      @evaluator_class = EvaluatorClassDefiner.new(definition.attributes, parent&.evaluator_class || Evaluator)
                                              .evaluator_class
      @to_create = definition.to_create || parent&.own_to_create
      @constructor = definition.constructor || parent&.own_constructor
      @callbacks = [*parent&.own_callbacks, *definition.callbacks]
      @callbacks_by_name = @callbacks.group_by(&:name)
      @attribute_list = @evaluator_class.attribute_list
      @default_assignment = Assignment.new(self, [])
      forget_assignments
    end

    def to_create = @to_create || Internal.to_create
    def constructor = @constructor || Internal.constructor

    def callbacks_named(name)
      own = @callbacks_by_name.fetch(name, NO_CALLBACKS)
      shared = Internal.callbacks
      shared.empty? ? own : shared.select { |callback| callback.name == name } + own
    end

    # Copy-on-write: runs in other threads keep reading the previous table.
    def assignment_for(overrides)
      return @default_assignment if overrides.empty?

      override_names = overrides.keys
      forget_assignments unless @aliases == FactoryBot.aliases
      @assignments[override_names] ||
        Assignment.new(self, override_names).tap do |assignment|
          @assignments = @assignments.merge(override_names => assignment)
        end
    end

    protected

    def own_to_create = @to_create
    def own_constructor = @constructor
    def own_callbacks = @callbacks

    private

    # FactoryBot.aliases is a plain array users append to at any time.
    def forget_assignments
      @assignments = {}
      @aliases = FactoryBot.aliases.dup
    end
  end
end
