# frozen_string_literal: true

require 'fast_rspec/rspec/support/fuzzy_matcher'

module RSpec
  module Matchers
    # Lets a matcher be combined with others and stand in for a value inside other matchers.
    module Composable
      # Shows a matcher by its description within the `inspect` of a collection.
      DescribableItem = Struct.new(:item) do
        def inspect = "(#{item.description})"

        def pretty_print(printer) = printer.text(inspect)
      end

      def and(matcher) = BuiltIn::Compound::And.new(self, matcher)
      alias & and

      def or(matcher) = BuiltIn::Compound::Or.new(self, matcher)
      alias | or

      def ===(value) = matches?(value)

      module_function

      def surface_descriptions_in(item)
        if Matchers.is_a_describable_matcher?(item)
          DescribableItem.new(item)
        elsif Hash === item
          item.to_a.to_h { |key, value| [surface_descriptions_in(key), surface_descriptions_in(value)] }
        elsif Struct === item || unreadable_io?(item)
          Support::ObjectFormatter.format(item)
        elsif should_enumerate?(item)
          item.map { |subitem| surface_descriptions_in(subitem) }
        else
          item
        end
      end

      def should_enumerate?(item)
        Array === item && item.none? { |subitem| subitem.equal?(item) }
      end

      # STDOUT is Enumerable but raises when enumerated, as the pretty printer would.
      def unreadable_io?(object)
        return false unless IO === object

        object.each {} # rubocop:disable Lint/EmptyBlock -- only whether it raises matters
        false
      rescue IOError
        true
      end

      private

      # Matchers keep state from a match, and the same one may be tried on several values.
      def values_match?(expected, actual)
        Support::FuzzyMatcher.values_match?(with_matchers_cloned(expected), actual)
      end

      def description_of(object) = Support::ObjectFormatter.format(object)

      def with_matchers_cloned(object)
        if Matchers.is_a_matcher?(object)
          object.clone
        elsif Hash === object
          object.to_a.to_h { |key, value| [with_matchers_cloned(key), with_matchers_cloned(value)] }
        elsif should_enumerate?(object)
          object.map { |subobject| with_matchers_cloned(subobject) }
        else
          object
        end
      end
    end
  end
end
