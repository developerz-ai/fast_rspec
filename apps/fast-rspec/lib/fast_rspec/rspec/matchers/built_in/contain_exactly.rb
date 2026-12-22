# frozen_string_literal: true

module RSpec
  module Matchers
    module BuiltIn
      # Same elements in any order. Equal elements are found by hash; only what is left, such as
      # matchers that may fit several elements, has to be paired up.
      class ContainExactly < BaseMatcher
        autoload :PairingsMaximizer, 'fast_rspec/rspec/matchers/built_in/contain_exactly/pairings_maximizer'

        PAIRED = Object.new.freeze
        private_constant :PAIRED

        def matches?(actual)
          @best_solution = nil
          super
        end

        def failure_message
          unless Array === actual
            return 'expected a collection that can be converted to an array with ' \
                   "`#to_ary` or `#to_a`, but got #{actual_formatted}"
          end

          message = line('expected collection contained', surface_descriptions_in(expected)) +
                    line('actual collection contained', actual)
          missing = surface_descriptions_in(missing_items)
          message += line('the missing elements were', missing) unless missing.empty?
          message += line('the extra elements were', extra_items) unless extra_items.empty?
          message
        end

        def failure_message_when_negated = "expected #{actual_formatted} not to #{description}"

        def description = "contain exactly#{EnglishPhrasing.list(surface_descriptions_in(expected))}"

        private

        def match(expected, actual)
          return false unless convertible?(actual)

          @actual = actual.respond_to?(:to_ary) ? actual.to_ary : actual.to_a
          return false unless @actual

          expected.size == @actual.size && (all_paired?(*without_equal_elements) || all_paired?(expected, @actual))
        end

        def convertible?(actual)
          actual.respond_to?(:to_ary) || (!actual.nil? && actual.respond_to?(:to_a))
        end

        def safe_sort(array)
          array.sort
        rescue Support::AllExceptionsExceptOnesWeMustNotRescue
          array
        end

        def missing_items = best_solution.unmatched_expected_indexes.map { |index| expected[index] }
        def extra_items = best_solution.unmatched_actual_indexes.map { |index| actual[index] }

        def best_solution = @best_solution ||= solve(expected, actual)

        def solve(expecteds, actuals) = PairingsMaximizer.new(*match_table(expecteds, actuals)).find_best_solution

        def all_paired?(expecteds, actuals)
          expecteds.empty? || solve(expecteds, actuals).unmatched_item_count.zero?
        end

        # Drops each expected element along with an equal actual one. A matcher may be left without
        # a partner that way, so this can prove that everything matches, but not the opposite.
        def without_equal_elements
          last_index_of = {}
          previous_equal = @actual.each_with_index.map do |item, index|
            previous = last_index_of[item]
            last_index_of[item] = index
            previous
          end
          rest = @actual.dup
          unpaired = expected.reject do |item|
            index = last_index_of[item]
            next unless index && item == @actual[index]

            last_index_of[item] = previous_equal[index]
            rest[index] = PAIRED
          end
          [unpaired, unpaired.empty? ? unpaired : rest.reject { |item| PAIRED.equal?(item) }]
        rescue Support::AllExceptionsExceptOnesWeMustNotRescue # an element without a usable `hash`
          [expected, @actual]
        end

        # Which actual indexes each expected one could be paired with, and the reverse.
        def match_table(expecteds, actuals)
          plain, others = actuals.each_index.partition { |index| plain?(actuals[index]) }
          plain = plain.group_by { |index| actuals[index] }
          actuals_for = expecteds.each_with_index.to_h do |item, index|
            candidates = plain?(item) ? (plain.fetch(item, []) + others).sort : actuals.each_index
            [index, candidates.select { |candidate| values_match?(item, actuals[candidate]) }]
          end
          [actuals_for, invert(actuals_for, actuals.size)]
        end

        def invert(actuals_for, actual_size)
          expecteds_for = Array.new(actual_size) { |index| [index, []] }.to_h
          actuals_for.each do |expected, indexes|
            indexes.each { |index| expecteds_for[index] << expected }
          end
          expecteds_for
        end

        # Whether it equals others of its kind exactly when their hashes do.
        def plain?(item)
          case item
          when Integer, Symbol, nil, true, false then true
          when String then item.instance_of?(String)
          else false
          end
        end

        def line(prefix, items) = "#{"#{prefix}:".ljust(32)}#{description_of(safe_sort(items))}\n"
      end
    end
  end
end
