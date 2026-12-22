# frozen_string_literal: true

module Minitest
  # The reporter protocol: start, then prerecord and record around each test, then report.
  class AbstractReporter
    def initialize
      @mutex = Mutex.new
    end

    def start; end

    def prerecord(klass, name); end

    def record(result); end

    def report; end

    def passed? = true

    def synchronize(&) = @mutex.synchronize(&)
  end

  class Reporter < AbstractReporter
    attr_accessor :io, :options

    def initialize(io = $stdout, options = {})
      super()
      self.io = io
      self.options = options
    end
  end

  # The dots, or one line per test with --verbose.
  class ProgressReporter < Reporter
    def prerecord(klass, name)
      return unless options[:verbose]

      io.print "#{klass.name}##{name} = "
      io.flush
    end

    def record(result)
      return io.print(result.result_code) unless options[:verbose]

      io.print format('%.2f s = ', result.time)
      io.print result.result_code
      io.puts
    end
  end

  # Counts, without printing: the base class for reporters with their own output.
  class StatisticsReporter < Reporter
    attr_accessor :assertions, :count, :results, :start_time, :total_time,
                  :failures, :errors, :warnings, :skips

    def initialize(io = $stdout, options = {})
      super
      self.assertions = 0
      self.count = 0
      self.results = []
    end

    def passed? = results.all?(&:skipped?)

    def start
      self.start_time = Minitest.clock_time
    end

    def record(result)
      self.count += 1
      self.assertions += result.assertions
      results << result unless result.passed?
    end

    def report
      totals = results.map { |result| result.failure.class }.tally
      totals.default = 0

      self.total_time = Minitest.clock_time - start_time
      self.failures = totals[Assertion]
      self.errors = totals[UnexpectedError]
      self.warnings = totals[UnexpectedWarning]
      self.skips = totals[Skip]
    end
  end

  # The header before the run; failure details and totals after it.
  class SummaryReporter < StatisticsReporter
    attr_accessor :sync, :old_sync

    def start
      super
      # A line at a time: the IOs that plugins put here, minitest-rg's say, take no more.
      io.puts "Run options: #{options[:args]}"
      io.puts
      io.puts '# Running:'
      io.puts

      self.sync = io.respond_to?(:sync=)
      return unless sync

      self.old_sync = io.sync
      io.sync = true
    end

    def report
      super
      io.sync = old_sync if sync

      io.puts unless options[:verbose] # ends the line of dots
      io.puts
      io.puts statistics
      aggregated_results(io)
      io.puts summary
    end

    def statistics
      format('Finished in %<time>.6fs, %<runs>.4f runs/s, %<assertions>.4f assertions/s.',
             time: total_time, runs: count / total_time, assertions: assertions / total_time)
    end

    def aggregated_results(io)
      shown = show_skips? ? results : results.reject(&:skipped?)
      hidden_codes = options[:skip] || []

      shown.each.with_index(1) do |result, number|
        io.puts format("\n%<number>3d) %<result>s", number: number, result: result) unless
          hidden_codes.include?(result.result_code)
      end
      io.puts
      io
    end

    def to_s = aggregated_results(StringIO.new(''.b)).string

    def summary
      line = "#{count} runs, #{assertions} assertions, #{failures} failures, #{errors} errors, #{skips} skips"
      line += ", #{warnings} warnings" if options[:Werror]
      return line if show_skips? || ENV['MT_NO_SKIP_MSG'] || results.none?(&:skipped?)

      "#{line}\n\nYou have skipped tests. Run with --verbose for details."
    end

    private

    def show_skips? = options[:verbose] || options[:show_skips]
  end

  # What a run reports to: fans every call out. Plugins edit its `reporters`.
  class CompositeReporter < AbstractReporter
    attr_accessor :reporters

    def initialize(*reporters)
      super()
      self.reporters = reporters
    end

    def io = reporters.first.io

    def <<(reporter)
      reporters << reporter
    end

    def passed? = reporters.all?(&:passed?)

    def start = reporters.each(&:start)

    # Old third-party reporters predate prerecord.
    def prerecord(klass, name)
      reporters.each { |reporter| reporter.prerecord(klass, name) if reporter.respond_to?(:prerecord) }
    end

    def record(result) = reporters.each { |reporter| reporter.record(result) }

    def report = reporters.each(&:report)
  end
end
