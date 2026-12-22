# frozen_string_literal: true

module RSpec
  module Rails
    module Matchers
      class BeANew < BaseMatcher
        def with(expected_attributes)
          attributes.merge!(expected_attributes.stringify_keys)
          self
        end

        def match(model_class, actual)
          @new_instance = actual.is_a?(model_class) && actual.new_record?
          @new_instance && mismatches.empty?
        end

        def failure_message
          parts = []
          parts << "expected #{actual.inspect} to be a new #{expected.inspect}" unless @new_instance
          parts << describe_mismatches if mismatches.any?
          parts.join(' and ')
        end

        private

        def attributes
          @attributes ||= {}
        end

        def mismatches
          attributes.reject { |name, value| values_match?(value, actual.attributes[name]) }
        end

        def describe_mismatches
          described = surface_descriptions_in(mismatches).inspect
          subject = mismatches.one? ? "attribute #{described} was" : "attributes #{described} were"
          "#{subject} not set on #{actual.inspect}"
        end
      end

      # An unsaved record of the class: `be_a_new(Post).with(title: 'Hi')`.
      def be_a_new(model_class) = BeANew.new(model_class)
    end
  end
end
