# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # Adds up coverage of the same code from different runs.
  module Combine
    # Whole results, keyed by file.
    module ResultsCombiner
      module_function

      def combine(*results)
        results.each_with_object({}) do |result, combined|
          result&.each { |path, modes| combined[path] = combined.key?(path) ? add(combined[path], modes) : modes }
        end
      end

      # What only one side measured stays as it is.
      def add(modes_a, modes_b)
        modes_a.merge(modes_b) { |mode, a, b| a && b ? COMBINERS.fetch(mode).combine(a, b) : a || b }
      end
    end

    # A line is relevant when either side says so.
    module LinesCombiner
      module_function

      def combine(coverage_a, coverage_b)
        longer, shorter = coverage_a.size >= coverage_b.size ? [coverage_a, coverage_b] : [coverage_b, coverage_a]
        longer.each_with_index.map do |hits, index|
          other = shorter[index]
          hits && other ? hits + other : hits || other
        end
      end
    end

    # Coverage numbers the conditions of a file, and a file loaded another way gets other numbers:
    # the same type at the same place is the same branch.
    module BranchesCombiner
      module_function

      def combine(coverage_a, coverage_b)
        conditions = {}
        [coverage_a, coverage_b].each do |table|
          table.each do |condition, arms|
            _condition, combined = conditions[identity(condition)] ||= [condition, {}]
            arms.each { |arm, hits| (combined[identity(arm)] ||= [arm, 0])[1] += hits }
          end
        end
        conditions.each_value.to_h { |condition, arms| [condition, arms.each_value.to_h { |arm, hits| [arm, hits] }] }
      end

      def identity(key)
        type, _id, *position = SourceFile::KeyParser.parse_branch(key)
        [type, *position]
      end
    end

    # A macro's method belongs to many classes and is one piece of code.
    module MethodsCombiner
      module_function

      def combine(coverage_a, coverage_b)
        methods = {}
        [coverage_a, coverage_b].each do |table|
          table.each { |key, hits| (methods[SourceFile::KeyParser.parse_method(key).drop(2)] ||= [key, 0])[1] += hits }
        end
        methods.each_value.to_h { |key, hits| [key, hits] }
      end
    end

    COMBINERS = { 'lines' => LinesCombiner, 'branches' => BranchesCombiner, 'methods' => MethodsCombiner }.freeze
    private_constant :COMBINERS
  end
end
