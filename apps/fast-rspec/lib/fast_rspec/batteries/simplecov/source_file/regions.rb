# frozen_string_literal: true

module SimpleCov
  class SourceFile
    # Builds a file's Branch and Method objects from Coverage's tables.
    class Regions
      def initialize(source_file, skipped_ranges)
        @source_file = source_file
        @skipped_ranges = skipped_ranges
      end

      def branches
        table = @source_file.coverage_data['branches'] || {}
        regions = table.flat_map do |condition, arms|
          _type, _id, *position = KeyParser.parse_branch(condition)
          generated?(:branches, position.first) ? [] : arms_of(position, arms)
        end
        regions.each { |branch| branch.skipped! if skipped?(branch) || skipped_line?(branch.report_line) }
      end

      def methods
        table = @source_file.coverage_data['methods'] || {}
        regions = table.filter_map do |key, hits|
          owner, name, *position = KeyParser.parse_method(key)
          next if generated?(:methods, [name, position.first])

          Method.new(@source_file, [owner, name, *position], hits)
        end
        regions.each { |method| method.skipped! if skipped?(method) }
      end

      private

      def arms_of(condition, arms)
        arms.filter_map do |arm, hits|
          type, _id, *position = KeyParser.parse_branch(arm)
          # Ruby reports the `else` that is not there at its condition's own position.
          next if type == :else && position == condition && ::SimpleCov.ignored_branch?(:implicit_else)

          Branch.new(start_line: position[0], end_line: position[2], coverage: hits,
                     inline: position.first == condition.first, type: type)
        end
      end

      def skipped?(region) = @skipped_ranges.any? { |range| region.overlaps_with?(range) }

      def skipped_line?(number) = @skipped_ranges.any? { |range| range.cover?(number) }

      # Made by a macro's module_eval with __FILE__ and __LINE__, like Rails' delegate.
      def generated?(kind, place)
        return false unless ignores_generated?(kind)

        @written ||= StaticCoverageExtractor.positions(@source_file) || {}
        @written.key?(kind) && !@written[kind].include?(place)
      end

      def ignores_generated?(kind)
        return ::SimpleCov.ignored_branch?(:eval_generated) if kind == :branches

        ::SimpleCov.ignored_method?(:eval_generated)
      end
    end
  end
end
