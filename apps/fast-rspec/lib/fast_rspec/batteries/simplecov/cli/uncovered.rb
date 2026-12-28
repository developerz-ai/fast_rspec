# frozen_string_literal: true

module SimpleCov
  module CLI
    # The files with the lowest coverage, worst first.
    class Uncovered < Command
      Row = Struct.new(:file, :percent, :covered, :total, :missing)
      private_constant :Row

      def initialize(...)
        super
        @criterion = :line
        @threshold = 100.0
        @top = 10
      end

      private

      def define_options(parser)
        define_report_options(parser)
        parser.on('--threshold N', Float) { |percent| @threshold = percent }
        parser.on('--top N', Integer) do |count|
          raise OptionParser::InvalidArgument, 'must not be negative' if count.negative?

          @top = count
        end
        parser.on('--criterion C') { |name| @criterion = name.to_sym }
        parser.on('--missing') { @missing = true }
        parser.on('--annotate KIND') { |kind| @annotate = kind }
      end

      def call(_arguments)
        Annotations.check(@annotate, json: @json) if @annotate
        check_criterion
        rows = report.files.filter_map { |file, data| row(file, Entry.new(data)) }
        rows = rows.select { |row| row.percent < @threshold }.sort_by(&:percent).first(@top)
        return annotate(rows) if @annotate
        return print_json(rows.map { |row| row.to_h.compact }) if @json
        return say('nothing to report') if rows.empty?

        rows.each { |row| print_row(row) }
        0
      end

      def check_criterion
        return if CRITERIA.key?(@criterion)

        raise Failure, "unknown --criterion #{@criterion.inspect} (expected line, branch, or method)"
      end

      def row(file, entry)
        total = entry.total(@criterion)
        return unless total.positive?

        missing = entry.missed(@criterion) if @missing || @annotate
        Row.new(file, entry.percent(@criterion).to_f, entry.covered(@criterion), total, missing)
      end

      def print_row(row)
        missing = "  missing #{Ranges.text(row.missing)}" if row.missing&.any?
        stdout.puts("#{percentage(row.percent, width: 6)}  #{row.covered}/#{row.total}  #{row.file}#{missing}")
      end

      def annotate(rows)
        annotations = Annotations.new
        rows.each { |row| annotations.add(settings.relative(row.file), @criterion, row.missing) }
        annotations.print(stdout, @annotate)
        0
      end
    end
  end
end
