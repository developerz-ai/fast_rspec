# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # Adds up coverage of the same code from different runs.
  module Combine
    # Whole results, keyed by file.
    module ResultsCombiner
      module_function

      def combine(*results)
        sides = results.compact.each_with_object({}) do |result, by_path|
          result.each { |path, modes| (by_path[path] ||= []) << modes }
        end
        sides.transform_values { |measured| measured.one? ? measured.first : add(measured) }
      end

      # What only one side measured stays as it is.
      def add(sides)
        sides.flat_map(&:keys).uniq.to_h do |mode|
          tables = sides.filter_map { |modes| modes[mode] }
          [mode, tables.size > 1 ? COMBINERS.fetch(mode).combine(*tables) : tables.first]
        end
      end
    end

    # A line is relevant when any side says so.
    module LinesCombiner
      module_function

      def combine(first, *others)
        others.each_with_object(first.dup) { |lines, sums| add(sums, lines) }
      end

      # Without a block per line: a large app has a million of them, in every result.
      def add(sums, lines)
        sums[lines.size - 1] ||= nil if lines.size > sums.size
        index = 0
        while index < lines.size
          hits = lines[index]
          sums[index] = (sums[index] || 0) + hits if hits
          index += 1
        end
      end
    end

    # Coverage numbers the conditions of a file, and a file loaded another way gets other numbers:
    # the same type at the same place is the same branch.
    module BranchesCombiner
      module_function

      def combine(*tables)
        conditions = Tally.new { |condition| identity(condition) }
        tables.each do |table|
          table.each do |condition, arms|
            combined = conditions.entry(condition) { Tally.new { |arm| identity(arm) } }
            arms.each { |arm, hits| combined.add(arm, hits) }
          end
        end
        conditions.to_h.transform_values(&:to_h)
      end

      def identity(key)
        type, _id, *position = SourceFile::KeyParser.parse_branch(key)
        [type, *position]
      end
    end

    # A macro's method belongs to many classes and is one piece of code.
    module MethodsCombiner
      module_function

      def combine(*tables)
        methods = Tally.new { |key| SourceFile::KeyParser.parse_method(key).drop(2) }
        tables.each { |table| table.each { |key, hits| methods.add(key, hits) } }
        methods.to_h
      end
    end

    # Sums by what the block makes of a key, under the first key of each kind. The block is asked once
    # per key: every run has the same ones, and reading them takes longer than all the rest.
    class Tally
      def initialize(&identity)
        @identity = identity
        @entries = {} # by identity
        @known = {} # the same ones, by key
      end

      def add(key, hits)
        find(key) { 0 }[1] += hits
      end

      def entry(key, &) = find(key, &).last

      def to_h = @entries.each_value.to_h

      private

      def find(key) = @known[key] ||= (@entries[@identity.call(key)] ||= [key, yield])
    end
    private_constant :Tally

    COMBINERS = { 'lines' => LinesCombiner, 'branches' => BranchesCombiner, 'methods' => MethodsCombiner }.freeze
    private_constant :COMBINERS
  end
end
