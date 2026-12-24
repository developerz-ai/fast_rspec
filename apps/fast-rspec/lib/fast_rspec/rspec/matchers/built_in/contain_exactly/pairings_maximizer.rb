# frozen_string_literal: true

module RSpec
  module Matchers
    module BuiltIn
      class ContainExactly
        # Pairs as many expected with actual elements as possible, given which could go together
        # (both ways, by index). Which of several equally good pairings is chosen shows in the
        # failure message, so this finds the one that upstream's exhaustive search meets first.
        # A maximum matching is carried along to tell which choices still lead to an optimum,
        # which spares trying them all.
        class PairingsMaximizer
          Solution = Struct.new(:unmatched_expected_indexes, :unmatched_actual_indexes,
                                :indeterminate_expected_indexes, :indeterminate_actual_indexes) do
            def candidate? = indeterminate_expected_indexes.empty? && indeterminate_actual_indexes.empty?

            def unmatched_item_count = unmatched_expected_indexes.size + unmatched_actual_indexes.size
          end

          # What is certain so far.
          attr_reader :solution

          def initialize(expected_to_actual_matched_indexes, actual_to_expected_matched_indexes)
            @actuals_for = expected_to_actual_matched_indexes.transform_values(&:to_set)
            @expecteds_for = actual_to_expected_matched_indexes.transform_values(&:to_set)
            @solution = Solution.new([], [], @actuals_for.keys, @expecteds_for.keys)
            settle
          end

          def find_best_solution
            @expected_of = {} # by the actual one it has for now
            @actual_of = {}
            undecided.each { |expected| augment([expected]) }
            return everything_paired if everything_paired?

            until solution.candidate?
              expected = undecided.first
              pair(expected, @actuals_for[expected].find { |actual| keeps_optimum?(expected, actual) })
              settle
            end
            solution
          end

          private

          def undecided = solution.indeterminate_expected_indexes

          # Which pairing is chosen only shows in a failure message, and with nothing left over
          # there is none.
          def everything_paired?
            pairs = @expected_of.size
            pairs == undecided.size && pairs == solution.indeterminate_actual_indexes.size &&
              solution.unmatched_expected_indexes.empty? && solution.unmatched_actual_indexes.empty?
          end

          def everything_paired
            solution.indeterminate_expected_indexes.clear
            solution.indeterminate_actual_indexes.clear
            solution
          end

          # Sets aside what has no candidate left, and what has only each other.
          def settle
            solution.unmatched_expected_indexes.concat(
              set_aside(solution.indeterminate_expected_indexes, @actuals_for, @expecteds_for)
            )
            solution.unmatched_actual_indexes.concat(
              set_aside(solution.indeterminate_actual_indexes, @expecteds_for, @actuals_for)
            )
          end

          # Returns the ones without a candidate.
          def set_aside(indexes, candidates, reverse)
            unmatched, rest = indexes.partition { |index| candidates[index].empty? }
            rest.reject! do |index|
              next unless candidates[index].size == 1

              others = reverse[candidates[index].first]
              others.size == 1 && others.include?(index)
            end
            indexes.replace(rest)
            unmatched
          end

          # Finds one of the expected elements a partner, moving others to their alternatives where
          # needed. Breadth first: the way there can be too long for one method call per step.
          def augment(starts, without = nil)
            reached_from = { without => nil }
            queue = starts.dup
            queue.each do |expected|
              @actuals_for[expected].each do |actual|
                next if reached_from.key?(actual)

                reached_from[actual] = expected
                return move_up(actual, reached_from) unless @expected_of.key?(actual)

                queue << @expected_of[actual]
              end
            end
            false
          end

          def move_up(actual, reached_from)
            while actual
              expected = reached_from[actual]
              left = @actual_of[expected]
              assign(expected, actual)
              actual = left
            end
            true
          end

          def assign(expected, actual)
            @actual_of[expected] = actual
            @expected_of[actual] = expected
          end

          # Whether some maximum matching contains this pair; if so, it becomes the current one.
          def keeps_optimum?(expected, actual)
            previous = @actual_of[expected]
            return true if previous == actual

            displaced = @expected_of[actual]
            @expected_of.delete(previous)
            @actual_of.delete(displaced)
            assign(expected, actual)
            # One pair fewer if both were taken, unless someone left over can fill the gap.
            return true if previous.nil? || displaced.nil? || augment(left_over, actual)

            assign(displaced, actual)
            assign(expected, previous)
            false
          end

          def left_over = undecided.reject { |expected| @actual_of.key?(expected) }

          def pair(expected, actual)
            solution.indeterminate_expected_indexes.delete(expected)
            solution.indeterminate_actual_indexes.delete(actual)
            @expected_of.delete(actual)
            @actual_of.delete(expected)
            @actuals_for[expected].each { |other| @expecteds_for[other].delete(expected) }
            @expecteds_for[actual].each { |other| @actuals_for[other].delete(actual) }
          end
        end
      end
    end
  end
end
