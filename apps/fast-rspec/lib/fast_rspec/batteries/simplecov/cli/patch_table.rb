# frozen_string_literal: true

module SimpleCov
  module CLI
    # What a change covers of itself: a row for each file, and the sum of them.
    class PatchTable
      # Of a criterion on the lines that changed. +missing+: those lines on which something never ran.
      Score = Struct.new(:covered, :relevant, :missing) do
        def any? = relevant.positive?
        def percent = any? ? (covered * 100.0 / relevant).round(2) : 100.0

        # Exactly, as 64.4 has no float that is equal to it.
        def below?(minimum) = any? && Rational(covered * 100, relevant) < Rational(minimum.to_s)

        def cell(name, color:)
          percent = Color.colorize(format('%6.2f%%', self.percent), below?(100) ? :red : :green, enabled: color)
          "#{percent} (#{covered}/#{relevant}) #{name}"
        end
      end

      # +scores+: criterion => Score. Lines are always there, the others where the change has some.
      Row = Struct.new(:file, :scores) do
        def self.of(file, entry, lines)
          touched = lines.to_h { |line| [line, true] }
          scores = CRITERIA.to_h do |criterion, _name|
            hits = entry.hits(criterion).select { |line, _count| touched.key?(line) }
            missing = hits.filter_map { |line, count| line if count.zero? }.uniq.sort
            [criterion, Score.new(hits.count { |_line, count| count.positive? }, hits.size, missing)]
          end
          new(file, scores.select { |criterion, score| criterion == :line || score.any? })
        end

        def scored? = scores.each_value.any?(&:any?)

        # Such as `missing 3-4  branch 2`.
        def notes
          scores.filter_map do |criterion, score|
            "#{criterion == :line ? 'missing' : criterion} #{Ranges.text(score.missing, ', ')}" if score.missing.any?
          end
        end
      end

      def initialize(rows)
        @rows = rows
      end

      def empty? = @rows.empty?

      # Whether any criterion is.
      def below?(minimum) = totals.each_value.any? { |score| score.below?(minimum) }

      # Worst first.
      def lines(color:)
        rows = @rows.sort_by { |row| [row.scores[:line].percent, row.file] }
        rows = rows.map { |row| "  #{[*cells(row.scores, color), row.file, *row.notes].join('  ')}" }
        [*rows, "  Patch coverage: #{cells(totals, color).join(', ')}"]
      end

      def as_json
        @rows.map do |row|
          { file: row.file, **row.scores.transform_values { |score| { **score.to_h, percent: score.percent } } }
        end
      end

      def annotations
        @rows.each_with_object(Annotations.new) do |row, annotations|
          row.scores.each { |criterion, score| annotations.add(row.file, criterion, score.missing) }
        end
      end

      private

      def cells(scores, color) = scores.map { |criterion, score| score.cell(CRITERIA.fetch(criterion), color: color) }

      def totals
        @totals ||= CRITERIA.each_key.with_object({}) do |criterion, totals|
          scores = @rows.filter_map { |row| row.scores[criterion] }
          totals[criterion] = Score.new(scores.sum(&:covered), scores.sum(&:relevant)) if scores.any?
        end
      end
    end
  end
end
