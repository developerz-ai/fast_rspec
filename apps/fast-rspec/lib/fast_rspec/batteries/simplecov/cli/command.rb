# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/color'

module SimpleCov
  module CLI
    # What the commands have in common: options, colours, and how they end.
    class Command
      class HelpWanted < StandardError; end
      private_constant :HelpWanted

      def initialize(name, stdout, stderr)
        @name = name
        @stdout = stdout
        @stderr = stderr
        @settings = Settings.new(stderr)
      end

      # The exit code.
      def run(argv)
        call(parser.parse(argv))
      rescue HelpWanted
        @stdout.puts(Usage.new(@settings).of(@name))
        0
      rescue OptionParser::ParseError => e
        fail_with("#{e.message} (run `simplecov help` for usage)")
      rescue Failure => e
        fail_with(e.message)
      end

      private

      attr_reader :stdout, :settings

      def parser
        OptionParser.new do |parser|
          define_options(parser)
          parser.on('-h', '--help') { raise HelpWanted }
        end
      end

      def define_report_options(parser)
        parser.on('--input PATH') { |path| @input = path }
        parser.on('--no-color') { @plain = true }
        parser.on('--json') { @json = true }
      end

      # The report that the command is about.
      def report = @report ||= CoverageFile.new(@input || settings.report)

      def warn(message) = @stderr.puts("simplecov #{@name}: #{message}")

      def fail_with(message)
        warn(message)
        1
      end

      def say(message)
        stdout.puts("simplecov #{@name}: #{message}")
        0
      end

      def print_json(data)
        stdout.puts(JSON.pretty_generate(data))
        0
      end

      def color?
        @color = !@plain && Color.enabled?(stdout) if @color.nil?
        @color
      end

      def percentage(percent, width: 0)
        Color.colorize_percent(percent, format('%*.2f%%', width, percent), enabled: color?)
      end

      # One criterion of a file or group, as `coverage` and `report` print it.
      def statistics(criterion, percent, covered, total)
        label = "#{criterion.to_s.capitalize}:".ljust(8)
        stdout.puts("  #{label}#{percentage(percent.to_f)} (#{covered.to_i} / #{total.to_i})")
      end
    end
  end
end
