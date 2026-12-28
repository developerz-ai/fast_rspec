# frozen_string_literal: true

module SimpleCov
  module CLI
    # What has changed since an older report, file by file.
    class Diff < Command
      # Smaller ones, in percent, come from computing with floats.
      SMALLEST_CHANGE = 0.005

      # +deltas+: criterion => percent, for each one.
      Row = Struct.new(:file, :status, :deltas) do
        def changed?(threshold)
          deltas.each_value.any? { |delta| delta.abs > SMALLEST_CHANGE && delta.abs >= threshold }
        end

        # Without a file there is nothing to test.
        def worse? = status != 'removed' && deltas.each_value.any? { |delta| delta < -SMALLEST_CHANGE }
      end
      private_constant :Row

      NOTES = { 'added' => '  (new file)', 'removed' => '  (removed)' }.freeze
      private_constant :NOTES

      def initialize(...)
        super
        @threshold = 0.0
      end

      private

      def define_options(parser)
        define_report_options(parser)
        parser.on('--fail-on-drop') { @fail_on_drop = true }
        parser.on('--threshold N', Float) { |percent| @threshold = percent.abs }
      end

      def call(arguments)
        path = arguments.first or raise Failure, 'missing baseline argument'
        baseline = entries(CoverageFile.new(path))
        rows = compare(entries(report), baseline).select { |row| row.changed?(@threshold) }
        print_rows(rows.sort_by { |row| row.deltas[:line] })
        @fail_on_drop && rows.any?(&:worse?) ? 1 : 0
      end

      def print_rows(rows)
        if @json then print_json(rows.map { |row| as_json(row) })
        elsif rows.empty? then say('no per-file coverage changes')
        else rows.each { |row| print_row(row) }
        end
      end

      # Paths began with a slash once.
      def entries(report) = report.files.to_h { |file, data| [file.delete_prefix('/'), Entry.new(data)] }

      def compare(current, baseline)
        (current.keys | baseline.keys).map do |file|
          now = current[file]
          before = baseline[file]
          deltas = CRITERIA.keys.to_h { |criterion| [criterion, percent(now, criterion) - percent(before, criterion)] }
          Row.new(file, status(now, before), deltas)
        end
      end

      def status(now, before)
        return 'added' unless before

        now ? 'changed' : 'removed'
      end

      def percent(entry, criterion) = entry&.total(criterion)&.positive? ? entry.percent(criterion).to_f : 0.0

      def as_json(row)
        { file: row.file, status: row.status, **row.deltas.transform_keys { |criterion| :"#{criterion}_delta" } }
      end

      def print_row(row)
        shown = row.deltas.select { |criterion, delta| criterion == :line || delta.abs > SMALLEST_CHANGE }
        cells = shown.map { |criterion, delta| cell(delta, CRITERIA.fetch(criterion)) }
        stdout.puts("  #{cells.join('  ')}  #{row.file}#{NOTES[row.status]}")
      end

      def cell(delta, name)
        text = format('%<sign>s%<delta>6.2f%% %<name>s', sign: ('+' if delta.positive?), delta: delta, name: name)
        Color.colorize(text, delta.negative? ? :red : :green, enabled: color?)
      end
    end
  end
end
