# frozen_string_literal: true

require 'monitor'

module FactoryBot
  # Access to the current configuration.
  module Internal
    @configuration = Configuration.new
    LOADING = Monitor.new # definitions may use each other while they load
    private_constant :LOADING

    class << self
      attr_reader :configuration

      def reset_configuration = @configuration = Configuration.new

      # Spelled out rather than generated: several run on every build.
      def factories = @configuration.factories
      def sequences = @configuration.sequences
      def inline_sequences = @configuration.inline_sequences
      def traits = @configuration.traits
      def strategies = @configuration.strategies
      def callbacks = @configuration.callbacks
      def constructor = @configuration.constructor
      def to_create(&) = @configuration.to_create(&)
      def skip_create = @configuration.skip_create
      def initialize_with(&) = @configuration.initialize_with(&)
      def before(...) = @configuration.before(...)
      def after(...) = @configuration.after(...)
      def callback(...) = @configuration.callback(...)

      def register_factory(factory) = register(factories, factory)
      def register_sequence(sequence) = register(sequences, sequence)
      def register_trait(trait) = register(traits, trait)

      def register_inline_sequence(sequence)
        inline_sequences << sequence
        sequence
      end

      def register_strategy(name, strategy_class)
        strategies.register(name, strategy_class)
        Syntax::Methods.define_strategy_methods(name)
      end

      def register_default_strategies
        register_strategy(:build, Strategy::Build)
        register_strategy(:create, Strategy::Create)
        register_strategy(:attributes_for, Strategy::AttributesFor)
        register_strategy(:build_stubbed, Strategy::Stub)
        register_strategy(:null, Strategy::Null)
      end

      def factory_by_name(name)
        factories.find(name)
      rescue KeyError
        load_definitions_on_demand
        raise unless factories.registered?(name)

        retry
      end

      # Set by the zero-config wiring: a suite that never loads its definitions gets them when it
      # first asks for something they define. Any earlier could be before the suite loads them
      # itself, from a `before(:suite)` hook say, and loading them twice is an error.
      attr_writer :definitions_on_demand

      def load_definitions_on_demand
        LOADING.synchronize do
          next unless @definitions_on_demand

          @definitions_on_demand = false
          FactoryBot.find_definitions if factories.none?
        end
        nil
      end

      def sequence_by_name(name) = sequences.find(name)
      def strategy_by_name(name) = strategies.find(name)
      def trait_by_name(name, klass) = traits.find(name).tap { |trait| trait.klass = klass }

      def rewind_sequences
        sequences.each(&:rewind)
        rewind_inline_sequences
      end

      def rewind_inline_sequences = inline_sequences.each(&:rewind)

      def rewind_sequence(*uri_parts)
        raise ArgumentError, 'wrong number of arguments (given 0, expected 1+)' if uri_parts.empty?

        sequence_at(uri_parts).rewind
      end

      def set_sequence(*uri_parts, value)
        raise ArgumentError, 'wrong number of arguments (given 0, expected 2+)' if uri_parts.empty?

        sequence_at(uri_parts).set_value(value)
      end

      private

      def register(registry, item)
        item.names.each { |name| registry.register(name, item) }
        item
      end

      def sequence_at(uri_parts)
        uri = UriManager.build_uri(uri_parts)
        Sequence.find_by_uri(uri) || raise(KeyError, "Sequence not registered: '#{uri}'.")
      end
    end
  end
end
