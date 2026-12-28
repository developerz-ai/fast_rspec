# frozen_string_literal: true

module RSpec
  module Core
    # Loads the spec files, runs them and turns the outcome into an exit code.
    class Runner
      INTERRUPT_MESSAGE = "\nRSpec is shutting down and will print the summary report... " \
                          'Interrupt again to force quit ' \
                          '(warning: at_exit hooks will be skipped if you force quit).'

      # @private
      attr_reader :options, :configuration, :world

      # @private
      attr_writer :parallel

      class << self
        # Runs the specs when the process ends, for `ruby some_spec.rb`.
        def autorun
          if autorun_disabled?
            return RSpec.deprecate('Requiring `rspec/autorun` when running RSpec via the `rspec` command')
          end
          return if installed_at_exit? || running_in_drb?

          at_exit { perform_at_exit }
          @installed_at_exit = true
        end

        # @private
        def perform_at_exit
          # Do not run specs after the script itself failed.
          return unless $!.nil? || $!.is_a?(SystemExit) # rubocop:disable Style/SpecialGlobalVars -- English is not worth loading for this

          invoke
        end

        # Runs the suite given by ARGV and exits with its status.
        def invoke
          disable_autorun!
          @parallel = !installed_at_exit?
          status = run(ARGV, $stderr, $stdout).to_i
          exit(status) if status != 0
        ensure
          @parallel = false
        end

        # Runs the suite in this process and returns the exit status, 0 when everything passed.
        def run(args, err = $stderr, out = $stdout)
          parallel = take_parallel_permission
          trap_interrupt
          options = ConfigurationOptions.new(args)
          return options.options[:runner].call(options, err, out) if options.options[:runner]

          runner = new(options)
          runner.parallel = true if parallel
          runner.run(err, out)
        end

        def disable_autorun!
          @autorun_disabled = true
        end

        # @private
        # Workers are for the command only, once: whoever calls `run` from code may have set up
        # streams, a world or state of their own that has to stay in this process.
        def take_parallel_permission
          @parallel.tap { @parallel = false }
        end

        # @private
        def autorun_disabled? = @autorun_disabled ||= false

        # @private
        def installed_at_exit? = @installed_at_exit ||= false

        # @private
        # Whether this process is a DRb server (such as Spork) running specs for others.
        def running_in_drb?
          return false unless defined?(DRb) && (server = current_drb_server)&.alive?

          require 'socket'
          require 'uri'
          own_address = IPSocket.getaddress(Socket.gethostname)
          ['127.0.0.1', 'localhost', own_address].include?(URI(server.uri).host)
        rescue SocketError
          false
        end

        # @private
        def trap_interrupt
          trap('INT') { handle_interrupt }
        end

        # @private
        def handle_interrupt
          return exit!(1) if RSpec.world.wants_to_quit

          RSpec.world.wants_to_quit = true
          $stderr.puts(INTERRUPT_MESSAGE) # rubocop:disable Style/StderrPuts -- `warn` is silent under -W0
        end

        private

        def current_drb_server
          DRb.current_server
        rescue DRb::DRbServerNotFound
          nil
        end
      end

      def initialize(options, configuration = RSpec.configuration, world = RSpec.world)
        @options = options
        @configuration = configuration
        @world = world
        @parallel = false
        @partition = nil
      end

      def run(err, out)
        setup(err, out)
        if RSpec.world.wants_to_quit
          save_failures
          return @configuration.reporter.exit_early(exit_code)
        end

        status = run_specs(partitioned(@world.ordered_example_groups))
        persist_example_statuses
        status
      end

      # Applies the options and loads the spec files.
      def setup(err, out)
        FastRspec::Batteries.prepare(:rspec) if @parallel
        configure(err, out)
        return if RSpec.world.wants_to_quit

        @configuration.load_spec_files
        FastRspec::Batteries.install!(seed: @configuration.seed) if @parallel
      ensure
        @world.announce_filters
      end

      # Runs the given groups and returns the exit status.
      def run_specs(example_groups)
        examples_count = @world.example_count(example_groups)
        passed = @configuration.reporter.report(examples_count) do |reporter|
          if examples_count.zero? && @configuration.fail_if_no_examples && !empty_part?
            return @configuration.with_suite_hooks { @configuration.failure_exit_code }
          end

          run_groups(example_groups, reporter)
        end
        print_aftermath if parallel?
        save_failures

        exit_code(passed)
      end

      # @private
      def configure(err, out)
        @configuration.error_stream = err
        # A stream set by a file loaded before must not be replaced.
        @configuration.output_stream = out if @configuration.output_stream == $stdout
        @options.configure(@configuration)
      end

      # @private
      def exit_code(examples_passed = false) # rubocop:disable Style/OptionalBooleanParameter -- public signature
        return @configuration.error_exit_code || @configuration.failure_exit_code if @world.non_example_failure

        examples_passed ? 0 : @configuration.failure_exit_code
      end

      private

      # The groups that are for this machine, if several divide the suite among them.
      def partitioned(example_groups)
        return example_groups unless @parallel && (@partition = FastRspec::Runner::Partition.take)

        require 'fast_rspec/rspec/core/parallel'
        with_examples = example_groups.reject { |group| group.descendant_filtered_examples.empty? }
        pieces = Parallel::Pieces
        titles = pieces.titles_in(with_examples)
        parts = @partition.select(with_examples, chunks: pieces.method(:of), titles: titles) do |group|
          [Parallel.log_group(group), group.descendant_filtered_examples.map(&:id)]
        end
        parts.each { |group, ids| pieces.keep(group, ids) if ids }.map(&:first)
      end

      # A part may be empty, but not the whole selection. Its files are the same for every part, so all of
      # them come to the same answer.
      def empty_part? = @partition&.files&.any?

      def run_groups(example_groups, reporter)
        if parallel?
          passed = Parallel.run(example_groups, @configuration, reporter)
          return passed unless passed.nil?
        end

        @configuration.with_suite_hooks do
          next Parallel.run_serially(example_groups, reporter) if parallel? || (@partition && measurable?)

          example_groups.map { |group| group.run(reporter) }.all?
        end
      end

      def parallel?
        return false if FastRspec.configuration.workers < 2 || !measurable?

        require 'fast_rspec/rspec/core/parallel'
        true
      end

      # Whether this run says how long the groups take. The timings of a divided suite are made from all of
      # its parts, so each has to, even one with a single worker. A bisect depends on everything running
      # here, in order.
      def measurable?
        @parallel && !@configuration.dry_run? && !bisecting? && !FastRspec::Detect.measuring?
      end

      # Not loaded means there cannot be one.
      def bisecting?
        !Formatters.autoload?(:BaseBisectFormatter) &&
          @configuration.formatters.any?(Formatters::BaseBisectFormatter)
      end

      # For `fast_rspec report`.
      def save_failures
        return if !@parallel || @configuration.dry_run?

        reporter = @configuration.reporter
        failures = reporter.failed_examples.map do |example|
          { name: example.full_description, file: example.file_path, line: example.metadata[:line_number],
            error: example.exception, run: [example.id] }
        end
        failures.concat(reporter.non_example_errors.map { |error| { error: error } })
        FastRspec::Runner::FailedTests.save(:rspec, failures)
      end

      # Only between lines meant for people, never in the output of, say, the JSON formatter. That a
      # result is not the first one has to be said all the same.
      def print_aftermath
        clashes, first_failure = Parallel.take_aftermath
        if read_by_people?
          lines = clashes + first_failure
          @configuration.output_stream.puts(*lines) if lines.any?
        elsif clashes.any?
          @configuration.error_stream.puts(*clashes)
        end
      end

      def read_by_people?
        output = @configuration.output_stream
        writers = @configuration.formatters.grep(Formatters::BaseFormatter).select do |formatter|
          stream = formatter.output
          stream = stream.output if stream.is_a?(OutputWrapper)
          stream.equal?(output)
        end
        writers.any? && writers.all?(Formatters::BaseTextFormatter)
      end

      def persist_example_statuses
        path = @configuration.example_status_persistence_file_path
        return if path.nil? || @configuration.dry_run

        ExampleStatusPersister.persist(@world.all_examples, path)
      rescue SystemCallError => e
        RSpec.warning "Could not write example statuses to #{path} (configured as " \
                      '`config.example_status_persistence_file_path`) due to a system error: ' \
                      "#{e.inspect}. Please check that the config option is set to an accessible, " \
                      'valid file path', call_site: nil
      end
    end
  end
end
