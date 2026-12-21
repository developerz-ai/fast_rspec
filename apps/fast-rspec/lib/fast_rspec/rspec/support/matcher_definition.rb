# frozen_string_literal: true

module RSpec
  # Lets matcher libraries say what a matcher is, so support and mocks can recognise one
  # without knowing rspec-expectations.
  module Support
    class << self
      def matcher_definitions = @matcher_definitions ||= []

      def register_matcher_definition(&block)
        matcher_definitions << block
      end

      def deregister_matcher_definition(&block)
        matcher_definitions.delete(block)
      end

      def is_a_matcher?(object)
        matcher_definitions.any? { |definition| definition.call(object) }
      end

      def rspec_description_for_object(object)
        is_a_matcher?(object) && object.respond_to?(:description) ? object.description : object
      end
    end
  end
end
