# frozen_string_literal: true

module FactoryBot
  # Everything registered so far, plus the behavior shared by all factories.
  # FactoryBot.reload replaces the whole object.
  class Configuration
    DEFAULT_CONSTRUCTOR = proc { new }
    DEFAULT_TO_CREATE = :save!.to_proc

    attr_reader :factories, :sequences, :traits, :strategies, :inline_sequences, :constructor, :callbacks

    def initialize
      @factories = unique_registry('Factory')
      @sequences = unique_registry('Sequence')
      @traits = unique_registry('Trait')
      @strategies = Registry.new('Strategy')
      @inline_sequences = InlineSequences.new
      @callbacks = []
      @constructor = DEFAULT_CONSTRUCTOR
      @to_create = DEFAULT_TO_CREATE
    end

    def initialize_with(&block) = @constructor = block
    def to_create(&block) = block ? @to_create = block : @to_create
    def skip_create = @to_create = ->(_instance) {}
    def before(*names, &) = callback(*names.map { |name| "before_#{name}" }, &)
    def after(*names, &) = callback(*names.map { |name| "after_#{name}" }, &)
    def callback(*names, &block) = @callbacks.concat(names.map { |name| Callback.new(name, block) })

    private

    def unique_registry(name) = Decorator::DisallowsDuplicatesRegistry.new(Registry.new(name))
  end
end
