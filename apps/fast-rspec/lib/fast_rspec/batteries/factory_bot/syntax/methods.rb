# frozen_string_literal: true

module FactoryBot
  module Syntax
    # `build`, `create`, … for test classes. Every registered strategy adds `name`,
    # `name_list` and `name_pair`.
    module Methods
      @strategy_names = []

      class << self
        # The methods look their strategy up by name, so registering a name again only
        # has to swap the class; redefining them would flush Ruby's method caches on every reload.
        def define_strategy_methods(strategy_name)
          name = strategy_name.to_sym
          return if @strategy_names.include?(name)

          @strategy_names << name
          define_single(name)
          define_list(name)
          define_pair(name)
        end

        # A two-argument block of a `_list` call also gets the index.
        def with_index(block, index)
          block&.arity == 2 ? ->(instance) { block.call(instance, index) } : block
        end

        private

        def define_single(strategy_name)
          replace_method(strategy_name) do |name, *traits_and_overrides, &block|
            FactoryRunner.new(name, strategy_name, traits_and_overrides).run(&block)
          end
        end

        def define_list(strategy_name)
          replace_method(:"#{strategy_name}_list") do |name, amount, *traits_and_overrides, &block|
            raise ArgumentError, "count missing for #{strategy_name}_list" unless amount.respond_to?(:times)

            Array.new(amount) do |index|
              __send__(strategy_name, name, *traits_and_overrides, &Methods.with_index(block, index))
            end
          end
        end

        def define_pair(strategy_name)
          replace_method(:"#{strategy_name}_pair") do |name, *traits_and_overrides, &block|
            Array.new(2) { __send__(strategy_name, name, *traits_and_overrides, &block) }
          end
        end

        def replace_method(name, &)
          remove_method(name) if method_defined?(name, false) || private_method_defined?(name, false)
          define_method(name, &)
        end
      end

      def generate(*uri_parts, scope: nil)
        uri = UriManager.build_uri(uri_parts)
        sequence = Sequence.request(uri) || raise(KeyError, "Sequence not registered: #{uri}")
        increment_sequence(sequence, scope: scope)
      end

      def generate_list(*uri_parts, count, scope: nil)
        uri = UriManager.build_uri(uri_parts)
        sequence = Sequence.request(uri) || raise(KeyError, "Sequence not registered: '#{uri}'")
        Array.new(count) { increment_sequence(sequence, scope: scope) }
      end

      private

      def increment_sequence(sequence, scope: nil) = sequence.draw(scope)
    end
  end
end
