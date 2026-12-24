# frozen_string_literal: true

require 'fast_rspec/rspec/matchers/built_in/count_expectation'

module RSpec
  module Matchers
    module BuiltIn
      class Include < BaseMatcher
        include CountExpectation

        attr_reader :expecteds

        def initialize(*expecteds)
          raise ArgumentError, 'include() is not supported, please supply an argument' if expecteds.empty?

          super()
          @expecteds = expecteds
        end

        def matches?(actual) = check(actual, true)
        def does_not_match?(actual) = check(actual, false)

        def description
          improve_hash_formatting("include#{readable_list_of(expecteds)}#{count_expectation_description}")
        end

        def failure_message = respondable? ? message_for('to') : "#{super}#{not_respondable}"
        def failure_message_when_negated = respondable? ? message_for('not to') : "#{super}#{not_respondable}"

        # A diff works by line, so it would mark a line as missing that holds the expected
        # string among other things.
        def diffable?
          return true if !actual.is_a?(String) || !expected.is_a?(Array) || Regexp === expecteds.first

          # Raises if anything but strings is expected of a string, `include(1)` say, as upstream does.
          lines = actual.split("\n")
          expected.none? { |string| actual.include?(string) && !lines.include?(string) }
        end

        def expected = expecteds.one? && Hash === expecteds.first ? expecteds.first : expecteds

        private

        def check(actual, wanted)
          @actual = !actual.respond_to?(:include?) && actual.respond_to?(:to_hash) ? actual.to_hash : actual
          return false unless respondable?
          return expected_count_matches?(count_inclusions) == wanted if check_expected_count?

          @divergent_items = divergent_items(wanted)
          @divergent_items.empty?
        end

        def respondable? = actual.respond_to?(:include?)

        def not_respondable = ', but it does not respond to `include?`'

        def message_for(preposition)
          count = count_failure_reason('it is included') if has_expected_count?
          improve_hash_formatting("expected #{description_of(actual)} #{preposition} " \
                                  "include#{readable_list_of(@divergent_items)}#{count}")
        end

        def readable_list_of(items)
          described = surface_descriptions_in(items)
          return EnglishPhrasing.list(described) unless described.all?(Hash)

          " #{described.reduce(:merge).inspect}"
        end

        def divergent_items(wanted) = expecteds.flat_map { |item| divergence_of(item, wanted) }

        # Against a hash, an expected hash stands for its pairs; those are reported one by one.
        def divergence_of(item, wanted)
          if actual.is_a?(Hash) && item.is_a?(Hash)
            divergent_pairs(item, wanted)
          else
            included = actual.is_a?(Hash) ? key_in_hash?(item) : included_in_collection?(item)
            !!included == wanted ? [] : [item]
          end
        end

        # By `each`, as upstream: other methods may know nothing of what a subclass of Hash makes of it.
        def divergent_pairs(expected_hash, wanted)
          divergent = []
          expected_hash.each { |key, value| divergent << { key => value } if wanted == !pair_in_hash?(key, value) }
          divergent
        end

        def pair_in_hash?(expected_key, expected_value)
          value = actual.fetch(expected_key) do
            _, fuzzily_found = actual.find { |key, _| values_match?(expected_key, key) } || (return false)
            fuzzily_found
          end
          values_match?(expected_value, value)
        end

        def key_in_hash?(expected_key)
          exact = begin
            actual.key?(expected_key)
          rescue StandardError # a matcher whose `hash` or `eql?` fails is still worth comparing
            false
          end
          exact || actual.keys.any? { |key| values_match?(expected_key, key) }
        end

        def included_in_collection?(item)
          return actual.match?(item) if Regexp === item && String === actual
          return false if String === actual && !item.respond_to?(:to_str, true) # String#include? would raise
          return true if actual.include?(item)

          actual.respond_to?(:any?) && actual.any? { |value| values_match?(item, value) }
        end

        def check_expected_count?
          return false unless has_expected_count?

          if expecteds.size != 1
            raise NotImplementedError, 'Count constraint supported only when testing for a single value being included'
          end
          raise NotImplementedError, 'Count constraint on hash keys not implemented' if actual.is_a?(Hash)

          true
        end

        def count_inclusions
          @divergent_items = expected
          case actual
          when String then actual.scan(expected.first).size
          when Enumerable then actual.count { |value| values_match?(expecteds.first, value) }
          else raise NotImplementedError, 'Count constraints are implemented for Enumerable and String values only'
          end
        end
      end
    end
  end
end
