# frozen_string_literal: true

module RSpec
  module Matchers
    module BuiltIn
      # Subclasses say which slice of the actual value to look at.
      class StartOrEndWith < BaseMatcher
        def initialize(*expected)
          super(expected.length == 1 ? expected.first : expected)
          @actual_does_not_have_ordered_elements = false
        end

        def failure_message
          if @actual_does_not_have_ordered_elements
            "#{super}, but it does not have ordered elements"
          elsif !actual.respond_to?(:[])
            "#{super}, but it cannot be indexed using #[]"
          else
            super
          end
        end

        def description
          return super unless Hash === expected

          "#{EnglishPhrasing.split_words(self.class.matcher_name)} #{surface_descriptions_in(expected).inspect}"
        end

        private

        def match(expected, actual)
          return false unless actual.respond_to?(:[])

          (comparable_as_subset? && values_match?(expected, subset_of(actual))) ||
            values_match?(expected, element_of(actual))
        rescue ArgumentError # e.g. Hash#[] given a start and a length
          @actual_does_not_have_ordered_elements = true
          false
        end

        # Struct#length counts members, but a struct is compared as one element.
        def comparable_as_subset? = !(Struct === expected) && expected.respond_to?(:length)
      end

      class StartWith < StartOrEndWith
        private

        def subset_of(actual) = actual[0, expected.length]
        def element_of(actual) = actual[0]
      end

      class EndWith < StartOrEndWith
        private

        def subset_of(actual) = actual[-expected.length, expected.length]
        def element_of(actual) = actual[-1]
      end
    end
  end
end
