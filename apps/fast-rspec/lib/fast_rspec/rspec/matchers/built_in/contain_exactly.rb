# frozen_string_literal: true

module RSpec
  module Matchers
    module BuiltIn
      # Same elements in any order. Equal elements are found by hash; only what is left, such as
      # matchers that may fit several elements, has to be paired up.
      class ContainExactly < BaseMatcher
        autoload :PairingsMaximizer, 'fast_rspec/rspec/matchers/built_in/contain_exactly/pairings_maximizer'
        autoload :Signature, 'fast_rspec/rspec/matchers/built_in/contain_exactly/signature'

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

          @elements = @actual
          return same_elements? if @actual.instance_of?(Array)
          # A subclass of Array may load its elements in `each`, or count others than it holds. As upstream has it,
          # those it holds will do, and so will those it yields if there are as many as it says.
          return true if values_match?(safe_sort(expected), safe_sort(@actual))

          @elements = []
          @actual.each { |item| @elements << item } # TruffleRuby's Enumerable does not call an `each` of its own
          expected.size == @actual.size && same_elements?
        end

        def same_elements?
          expected.size == @elements.size && (rest_paired? || best_solution.unmatched_item_count.zero?)
        end

        # A null object may answer `nil?` with true, and is not nil.
        def convertible?(actual)
          actual.respond_to?(:to_ary) || (!(NilClass === actual) && actual.respond_to?(:to_a))
        end

        def safe_sort(array)
          array.sort
        rescue Support::AllExceptionsExceptOnesWeMustNotRescue
          array
        end

        def missing_items = best_solution.unmatched_expected_indexes.map { |index| expected[index] }
        def extra_items = best_solution.unmatched_actual_indexes.map { |index| @elements[index] }

        def best_solution = @best_solution ||= solve(expected, @elements)

        def solve(expecteds, actuals) = PairingsMaximizer.new(*match_table(expecteds, actuals)).find_best_solution

        # Of what is left without the equal elements. If there are none, that would be everything again.
        def rest_paired?
          expecteds, actuals = without_equal_elements
          return expecteds.empty? if expecteds.size == expected.size

          expecteds.empty? || solve(expecteds, actuals).unmatched_item_count.zero?
        end

        # Drops each expected element along with an equal actual one. A matcher may be left without
        # a partner that way, so this can prove that everything matches, but not the opposite.
        def without_equal_elements
          last_index_of = {}
          previous_equal = @elements.each_with_index.map do |item, index|
            previous = last_index_of[item]
            last_index_of[item] = index
            previous
          end
          rest = @elements.dup
          unpaired = expected.reject do |item|
            index = last_index_of[item]
            next unless index && same?(item, @elements[index])

            last_index_of[item] = previous_equal[index]
            rest[index] = PAIRED
          end
          [unpaired, unpaired.empty? ? unpaired : rest.reject { |item| PAIRED.equal?(item) }]
        rescue Support::AllExceptionsExceptOnesWeMustNotRescue # an element without a usable `hash`
          [expected, @elements]
        end

        # Two that are equal match, but not always if they hold something odd: [NaN] equals itself, and NaN does not.
        def same?(item, element) = item == element && (ordinary?(element) || values_match?(item, element))

        def ordinary?(item)
          case item
          when Float then !item.nan?
          when Array then item.instance_of?(Array) && item.all? { |inner| inner.equal?(item) || ordinary?(inner) }
          when Hash then item.instance_of?(Hash) && item.each_value.all? { |inner| ordinary?(inner) }
          else true
          end
        end

        # Which actual indexes each expected one could be paired with, and the reverse.
        def match_table(expecteds, actuals)
          signatures = actuals.map { |item| Signature.of(item) }
          others = actuals.each_index.select { |index| signatures[index].nil? }
          alike = (actuals.each_index.to_a - others).group_by { |index| signatures[index] }
          actuals_for = expecteds.each_with_index.to_h do |item, index|
            signature = Signature.of(item)
            candidates = signature ? (alike.fetch(signature, []) + others).sort : actuals.each_index
            [index, matching(item, candidates, actuals)]
          end
          [actuals_for, invert(actuals_for, actuals.size)]
        end

        # Only matchers have to be cloned for each comparison, which also makes plain ones of other collections.
        def matching(item, candidates, actuals)
          return candidates.select { |index| values_match?(item, actuals[index]) } if to_clone?(item)

          candidates.select { |index| Support::FuzzyMatcher.values_match?(item, actuals[index]) }
        end

        def to_clone?(item)
          case item
          when Hash then !Signature.plain?(item, Hash) || item.any? { |key, value| to_clone?(key) || to_clone?(value) }
          when Array
            !Signature.plain?(item, Array) || (should_enumerate?(item) && item.any? { |element| to_clone?(element) })
          else Matchers.is_a_matcher?(item)
          end
        end

        def invert(actuals_for, actual_size)
          expecteds_for = (0...actual_size).to_h { |index| [index, []] }
          actuals_for.each do |expected, indexes|
            indexes.each { |index| expecteds_for[index] << expected }
          end
          expecteds_for
        end

        def line(prefix, items) = "#{"#{prefix}:".ljust(32)}#{description_of(safe_sort(items))}\n"
      end
    end
  end
end
