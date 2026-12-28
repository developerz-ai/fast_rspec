# frozen_string_literal: true

module SimpleCov
  module CLI
    # The source of a file with how often each line ran, or the lines that never did.
    class Show < Command
      private

      def define_options(parser)
        define_report_options(parser)
        parser.on('--uncovered-only') { @uncovered_only = true }
      end

      def call(arguments)
        file = arguments.first
        return project if file.nil? && (@uncovered_only || @json)
        raise Failure, 'missing path (annotating needs one file; --uncovered-only sweeps the whole project)' unless file

        name, data = report.find(file)
        entry = Entry.new(data)
        raise Failure, "no line coverage for #{file} in #{report.path}" unless entry.lines
        return print_json(as_json(file, entry)) if @json
        return print_missed(file, entry.missed(:line)) if @uncovered_only

        stdout.puts(AnnotatedSource.new(entry, source(file, name, entry)).lines(color: color?))
        0
      end

      def project
        missed = report.files.map { |file, data| [settings.relative(file), Entry.new(data).missed(:line)] }
        missed = missed.reject { |_file, lines| lines.empty? }.sort
        return print_json(missed.map { |file, lines| { path: file, missed: lines } }) if @json

        warn('nothing uncovered') if missed.empty?
        missed.each { |file, lines| print_missed(file, lines) }
        0
      end

      def print_missed(file, lines)
        lines.empty? ? warn("nothing uncovered in #{file}") : stdout.puts("#{file}:#{Ranges.text(lines)}")
        0
      end

      def as_json(file, entry)
        lines = entry.hits(:line).map { |number, hits| { number: number, hits: hits } }
        { path: file, missed: entry.missed(:line), lines: lines, markers: entry.markers }
      end

      # The report's, or that of the file if it looks like the one that was measured.
      def source(file, name, entry)
        return entry.source if entry.source

        unless File.file?(name)
          raise Failure, "no source for #{file} in #{report.path} and no file at #{name}, " \
                         'regenerate the report with `source_in_json true`'
        end
        lines = File.readlines(name, chomp: true, encoding: Encoding::UTF_8).map(&:scrub)
        return lines if lines.size == entry.lines.size

        raise Failure, "#{file} has changed since the report (#{lines.size} lines now, #{entry.lines.size} " \
                       'recorded), regenerate the report'
      end
    end
  end
end
