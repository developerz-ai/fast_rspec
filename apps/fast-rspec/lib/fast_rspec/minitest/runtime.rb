# frozen_string_literal: true

module Minitest
  autoload :CommandLine, File.expand_path('options.rb', __dir__)

  # Class variables, because suites and tools reach for these two by name to stop autorun.
  # rubocop:disable Style/ClassVars
  @@installed_at_exit ||= false
  @@after_run = []

  # Runs the suite when the process exits.
  def self.autorun
    Warning[:deprecated] = true
    return if @@installed_at_exit

    @@installed_at_exit = true
    FastRspec::Batteries.prepare(:minitest)
    at_exit { run_at_exit }
  end

  def self.installed_at_exit? = @@installed_at_exit

  def self.after_run(&block)
    @@after_run << block
  end

  # A worker process runs those registered in it, by a test say, and leaves the ones it has inherited to its parent.
  def self.run_after_run_hooks(inherited: 0) = @@after_run.drop(inherited).reverse_each(&:call)
  def self.count_after_run_hooks = @@after_run.size
  private_class_method :run_after_run_hooks, :count_after_run_hooks
  # rubocop:enable Style/ClassVars

  class << self
    # `reporter` is set only while plugins initialise.
    attr_accessor :seed, :parallel_executor, :reporter, :info_signal, :allow_fork

    def cattr_accessor(name) = singleton_class.attr_accessor(name)

    def run(args = [])
      pooled = @at_exit_run
      @at_exit_run = false
      prepare_plugins(args)
      options = process_args(args)
      self.seed = options[:seed]
      srand(seed)
      FastRspec::Batteries.install!(seed: seed) if pooled
      @partition = partition = (FastRspec::Runner::Partition.take if pooled)

      reporter = build_reporter(options)
      finished = execute(reporter, options, pooled)
      reporter.report
      report_aftermath(reporter, options[:io]) if pooled

      # A plugin may have replaced the summary, and then nothing here knows the count.
      summary = reporter.reporters.grep(SummaryReporter).first
      return nothing_ran(partition, options) if finished && summary&.count&.zero?

      finished && reporter.passed?
    end

    def process_args(args = [])
      plugins = method(:add_plugin_options) if extensions.any?
      CommandLine.new(args, &plugins).options
    end

    def empty_run!(options)
      filter = options[:include] || options[:filter]
      return true unless filter

      warn "Nothing ran for filter: #{filter}"
      suggest_names(filter)
      nil
    end

    def run_all_suites(reporter, options) = __run(reporter, options)

    # Suites are shuffled. The serial ones go first: they report without taking the lock that
    # parallel ones share.
    def __run(reporter, options)
      suites = Runnable.runnables.shuffle
      suites, options = partitioned(suites, reporter, options) if @partition
      parallel, serial = suites.partition { |suite| suite.run_order == :parallel }
      suites = serial + parallel
      return parallel_executor.run_suites(suites, reporter, options) if @pooled

      suites.map { |suite| suite.run_suite(reporter, options) }
    end

    def run_one_method(klass, method_name)
      result = klass.new(method_name).run
      raise "#{klass}#run _must_ return a Result" unless result.is_a?(Result)

      result
    end

    def clock_time = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    private

    # A part of a suite may be empty, but not the whole selection. Its files are the same for every part, so
    # all of them come to the same answer.
    def nothing_ran(partition, options) = partition&.files&.any? || empty_run!(options)

    # The classes that are for this machine, if several divide the suite among them, and the options that say
    # which of their tests. That goes for this run only, and for none that its tests start.
    def partitioned(suites, reporter, options)
      partition = @partition
      @partition = nil
      require_relative 'pool/planner'
      require_relative 'pool/part_times'
      parallel_executor.get_ready(options) if parallel_executor.respond_to?(:get_ready)
      units = FastRspec::MinitestPool::Planner.new(options).units_of(partition, suites)
      reporter << FastRspec::MinitestPool::PartTimes.new(partition, units, options)
      [units.map(&:klass), options.merge(__parts: units.select(&:part).to_h { |unit| [unit.klass, unit.names] })]
    end

    def run_at_exit
      error = $! # rubocop:disable Style/SpecialGlobalVars -- the English name needs a require
      return if error && !(error.is_a?(SystemExit) && error.success?)

      passed = nil
      owner = Process.pid
      at_exit do
        next if Process.pid != owner && !allow_fork

        run_after_run_hooks
        exit(passed || false)
      end

      # Only this run gets the worker pool: `Minitest.run` called by a test stays in-process.
      @at_exit_run = true
      passed = run(ARGV)
    end

    # minitest 5 finds plugins by itself; in 6 they are opt-in.
    def prepare_plugins(args)
      return unless legacy_api?

      load_plugins unless args.delete('--no-plugins') || ENV['MT_NO_PLUGINS']
    end

    def add_plugin_options(opts, options)
      opts.separator ''
      opts.separator "Known extensions: #{extensions.join(', ')}"
      each_plugin_hook(:options) { |receiver, hook| receiver.public_send(hook, opts, options) }
    end

    def build_reporter(options)
      reporter = CompositeReporter.new(SummaryReporter.new(options[:io], options))
      reporter << ProgressReporter.new(options[:io], options) unless options[:quiet]
      self.reporter = reporter
      init_plugins(options)
      self.reporter = nil
      reporter
    end

    # True when every suite ran; nil when interrupted, by the user or by a reporter.
    def execute(reporter, options, pooled)
      tell_active_support
      @pooled = pooled && parallel_executor.respond_to?(:run_suites)
      parallel_executor.start if parallel_executor.respond_to?(:start)
      reporter.start
      begin
        run_all_suites(reporter, options)
        finished = true
      rescue Interrupt
        warn 'Interrupted. Exiting...'
      end
      parallel_executor.shutdown if parallel_executor.respond_to?(:shutdown)
      finished
    ensure
      @pooled = false
    end

    # Without Rails, `parallelize` starts processes of Active Support's own, as upstream. A number of workers that
    # FastRspec was told goes before the suite's all the same, unless that asks for a serial run.
    def tell_active_support
      theirs = parallel_executor
      return if !theirs.respond_to?(:parallelize_with) || theirs.respond_to?(:run_suites) || theirs.size < 2

      config = FastRspec.configuration
      return unless config.workers_forced?

      self.parallel_executor = theirs.class.new(size: config.workers, with: theirs.parallelize_with, threshold: 0)
    end

    def report_aftermath(reporter, io)
      reporter.reporters.grep(SummaryReporter).first&.then { |summary| save_failures(summary.results) }
      lines = parallel_executor.aftermath if parallel_executor.respond_to?(:aftermath)
      return if lines.nil? || lines.empty?

      io.puts
      io.puts lines.join("\n")
    end

    # For `fast_rspec report`.
    def save_failures(results)
      failures = results.reject { |result| result.passed? || result.skipped? }.map do |result|
        file, line = result.source_location
        { name: "#{result.klass}##{result.name}", file: file, line: line, error: result.failure.error,
          run: [FastRspec::Runner::Partition.relative(file_of(result) || file), '-n', result.name] }
      end
      FastRspec::Runner::FailedTests.save(:minitest, failures)
    end

    # That of the class, as the test may come from a module. Not every class is called after a constant.
    def file_of(result)
      Object.const_source_location(result.klass)&.first
    rescue NameError
      nil
    end

    def suggest_names(filter)
      require 'did_you_mean'

      names = Runnable.runnables.flat_map(&:runnable_methods)
      similar = DidYouMean::SpellChecker.new(dictionary: names).correct(filter)
      warn DidYouMean::Formatter.message_for(similar) unless similar.empty?
    rescue LoadError
      nil # suggestions are a nicety
    end
  end

  self.info_signal = 'INFO'
  self.allow_fork = false
  self.parallel_executor = Parallel.default_executor
end
