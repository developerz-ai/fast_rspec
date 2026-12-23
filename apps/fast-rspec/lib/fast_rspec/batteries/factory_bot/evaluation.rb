# frozen_string_literal: true

module FactoryBot
  # One run of a factory, as strategies see it.
  class Evaluation
    def initialize(factory, strategy, overrides)
      @factory = factory
      @assignment = factory.assignment_for(overrides)
      @evaluator = @assignment.evaluator_class.new(strategy, overrides)
      @built = false
      @completed = nil
    end

    # The instance with its attributes assigned; the same one however often it is asked for.
    def object
      return @object if @built

      @object, assigned = construct
      @built = true
      @evaluator.instance = @object
      @assignment.setters.each do |name, setter|
        @object.public_send(setter, @evaluator.__send__(name)) unless assigned&.include?(name)
      end
      @object
    end

    def hash
      @evaluator.instance = @assignment.null_object
      @assignment.hash_names.to_h { |name| [name, @evaluator.__send__(name)] }
    end

    def create(instance)
      to_create = @factory.to_create
      to_create.arity == 2 ? to_create.call(instance, @evaluator) : to_create.call(instance)
    end

    # Runs each callback once per instance, however many traits brought it in.
    def notify(name, instance)
      @factory.callbacks_named(name).each do |callback|
        next if completed?(callback, instance)

        callback.run(instance, @evaluator)
        @completed[callback] << instance
      end
    end

    private

    # Returns the new instance and the attributes its constructor already used.
    def construct
      constructor = @factory.constructor
      return [@factory.build_class.new, nil] if constructor.equal?(Configuration::DEFAULT_CONSTRUCTOR)

      scope = Decorator::ConstructorScope.new(@evaluator, @factory.build_class, @assignment.names)
      [scope.instance_exec(&constructor), scope.__invoked_methods__]
    end

    def completed?(callback, instance)
      @completed ||= Hash.new { |instances, key| instances[key] = [] }.compare_by_identity
      @completed[callback].any? { |seen| seen.equal?(instance) }
    end
  end
end
