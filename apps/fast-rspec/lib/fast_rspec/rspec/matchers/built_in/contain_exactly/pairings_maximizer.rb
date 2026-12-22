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
            @actuals_for = expected_to_actual_matched_indexes
            @expecteds_for = actual_to_expected_matched_indexes
            @solution = Solution.new([], [], @actuals_for.keys, @expecteds_for.keys)
            settle
          end

          def find_best_solution
            @partner_of = {} # actual => expected
            undecided.each { |expected| augment(expected, {}) }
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
            pairs = @partner_of.size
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
            rest.reject! { |index| candidates[index].one? && reverse[candidates[index].first] == [index] }
            indexes.replace(rest)
            unmatched
          end

          # Finds `expected` a partner, moving others to their alternatives where needed.
          def augment(expected, visited)
            @actuals_for[expected].any? do |actual|
              next if visited[actual]

              visited[actual] = true
              occupant = @partner_of[actual]
              @partner_of[actual] = expected if occupant.nil? || augment(occupant, visited)
            end
          end

          # Whether some maximum matching contains this pair; if so, it becomes the current one.
          def keeps_optimum?(expected, actual)
            return true if @partner_of[actual] == expected

            before = @partner_of.dup
            previous = @partner_of.key(expected)
            displaced = @partner_of[actual]
            @partner_of.delete(previous)
            @partner_of[actual] = expected
            # One pair fewer if both were taken, unless someone left over can fill the gap.
            return true if previous.nil? || displaced.nil? || augment_any({ actual => true })

            @partner_of = before
            false
          end

          def augment_any(visited)
            (undecided - @partner_of.values).any? { |expected| augment(expected, visited) }
          end

          def pair(expected, actual)
            solution.indeterminate_expected_indexes.delete(expected)
            solution.indeterminate_actual_indexes.delete(actual)
            @partner_of.delete(actual)
            @actuals_for[expected].each { |other| @expecteds_for[other] -= [expected] }
            @expecteds_for[actual].each { |other| @actuals_for[other] -= [actual] }
          end
        end
      end
    end
  end
end
