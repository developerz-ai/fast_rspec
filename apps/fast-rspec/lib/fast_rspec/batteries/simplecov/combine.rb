# frozen_string_literal: true

module SimpleCov
  # Adds up coverage of the same code from different runs.
  module Combine
    module_function

    # A side without data does not change the other.
    def combine(combiner, coverage_a, coverage_b)
      return coverage_a || coverage_b unless coverage_a && coverage_b

      combiner.combine(coverage_a, coverage_b)
    end

    # Whole results, keyed by file.
    module ResultsCombiner
      module_function

      def combine(*results)
        results.each_with_object({}) do |result, combined|
          result.each { |file, coverage| combined[file] = combine_file_coverage(combined[file], coverage) }
        end
      end

      def combine_file_coverage(coverage_a, coverage_b) = Combine.combine(FilesCombiner, coverage_a, coverage_b)
    end

    # The modes of one file.
    module FilesCombiner
      module_function

      def combine(coverage_a, coverage_b)
        combined = combiners.to_h do |mode, combiner|
          [mode, Combine.combine(combiner, coverage_a[mode], coverage_b[mode])]
        end
        combined.compact
      end

      def combiners
        combiners = { 'lines' => LinesCombiner }
        combiners['branches'] = BranchesCombiner if ::SimpleCov.branch_coverage?
        combiners['methods'] = MethodsCombiner if ::SimpleCov.method_coverage?
        combiners
      end
    end

    module LinesCombiner
      module_function

      def combine(coverage_a, coverage_b)
        coverage_a.zip(coverage_b).map { |hits_a, hits_b| merge_line_coverage(hits_a, hits_b) }
      end

      # An unhit line one side calls irrelevant is irrelevant: a simulated file guesses 0 where
      # Ruby itself knows better.
      def merge_line_coverage(hits_a, hits_b)
        sum = hits_a.to_i + hits_b.to_i
        sum unless sum.zero? && (hits_a.nil? || hits_b.nil?)
      end
    end

    module BranchesCombiner
      module_function

      def combine(coverage_a, coverage_b)
        coverage_a.merge(coverage_b) do |_condition, arms_a, arms_b|
          arms_a.merge(arms_b) { |_arm, hits_a, hits_b| hits_a + hits_b }
        end
      end
    end

    module MethodsCombiner
      module_function

      def combine(coverage_a, coverage_b)
        coverage_a.merge(coverage_b) { |_method, hits_a, hits_b| hits_a + hits_b }
      end
    end
  end
end
