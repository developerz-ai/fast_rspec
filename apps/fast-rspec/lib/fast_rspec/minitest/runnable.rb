# frozen_string_literal: true

module Minitest
  # Anything that can be run and reported: tests, specs, benchmarks. Subclasses register
  # themselves in Runnable.runnables.
  #
  # minitest 5 and 6 use different names for the class-level entry points and suites override
  # either, so every run passes through both:
  #
  #   run_suite(reporter, options)            6, whole class
  #     run(reporter, options)                5, whole class
  #       run(klass, name, reporter)          6, one method
  #         run_one_method(klass, name, reporter)   5, one method
  #
  # An override of `run` that takes any arguments is called as the bundled version would, and only so.
  class Runnable
    SIGNALS = Signal.list

    attr_accessor :assertions, :failures, :time
    attr_writer :metadata

    class << self
      def inherited(klass)
        runnables << klass
        super
      end

      # Shared by the whole hierarchy: `AnyTest.reset` empties the one list.
      # rubocop:disable Style/ClassVars
      def runnables = @@runnables

      def reset
        @@runnables = []
      end
      # rubocop:enable Style/ClassVars

      def methods_matching(pattern) = public_instance_methods(true).grep(pattern).map(&:to_s)

      def runnable_methods = raise(NotImplementedError, 'subclass responsibility')

      # :random, :parallel, or :alpha / :sorted.
      # minitest 6 no longer asks for the test order under its old name.
      def run_order = Minitest.legacy_api? ? test_order : :random

      def test_order = :random

      def filter_runnable_methods(options = {})
        names = runnable_methods
        # The tests that this machine runs, by class, of those that are divided among several.
        names &= options[:__parts].fetch(self, names) if options[:__parts]
        names &= options[:only_methods] if options[:only_methods]
        options.values_at(:include, :filter).each { |pattern| names = __matching(names, pattern) if pattern }
        names -= __matching(names, options[:exclude]) if options[:exclude]
        names
      end

      def run_suite(reporter, options = {})
        return run(reporter, options) if __run_takes_suites?

        __run_methods(filter_runnable_methods(options), reporter)
      end

      # (reporter, options = {}) or (klass, method_name, reporter)
      def run(first, second = {}, reporter = nil)
        return run_one_method(first, second, reporter) if reporter

        __run_methods(filter_runnable_methods(second), first)
      end

      def run_one_method(klass, method_name, reporter)
        reporter.prerecord(klass, method_name)
        reporter.record(Minitest.run_one_method(klass, method_name))
      end

      def with_info_handler(_reporter = nil, &) = on_signal(Minitest.info_signal, @_info_handler, &)

      def on_signal(name, action)
        return yield unless SIGNALS[name]

        begin
          previous = trap(name) do
            previous.call if previous.respond_to?(:call)
            action.call
          end
          yield
        ensure
          trap(name, previous)
        end
      end

      private

      # Test classes define class methods too, hence the __.

      # A pattern is a name or `Class#name`, a string written as "/regexp/", or an object of
      # Rails' or a plugin's with `===`.
      def __matching(names, pattern)
        if pattern.is_a?(String)
          source = pattern[%r{/(.*)/}, 1]
          return names & [pattern, pattern.delete_prefix("#{self}#")] unless source

          pattern = Regexp.new(source)
        end
        names.select { |name| pattern === name || pattern === "#{self}##{name}" } # rubocop:disable Style/CaseEquality
      end

      # What takes both forms is meant for whichever upstream's version has.
      def __run_takes_suites? = __run_accepts?(2) && (Minitest.legacy_api? || !__run_accepts?(3))

      def __run_accepts?(count)
        kinds = method(:run).parameters.map(&:first).tally
        required = kinds.fetch(:req, 0)
        count >= required && (kinds.key?(:rest) || count <= required + kinds.fetch(:opt, 0))
      end

      def __run_methods(names, reporter)
        return if names.empty?

        entry = __run_takes_suites? ? :run_one_method : :run
        current = started = nil
        @_info_handler = -> { __print_progress(reporter, current, started) }
        with_info_handler(*(reporter if Minitest.legacy_api?)) do
          names.each do |name|
            current = name
            started = Minitest.clock_time
            __send__(entry, self, name, reporter)
          end
        end
      end

      def __print_progress(reporter, name, started)
        unless reporter.passed?
          warn 'Current results:'
          warn reporter.reporters.grep(SummaryReporter).first
        end
        warn format('Current: %<suite>s#%<name>s %<time>.2fs',
                    suite: self, name: name, time: Minitest.clock_time - started)
      end
    end

    reset

    def initialize(name)
      self.name = name
      self.failures = []
      self.assertions = 0
    end

    # The odd spelling keeps a suite's own @name out of our way.
    def name = @NAME

    def name=(name)
      @NAME = name # rubocop:disable Naming/VariableName
    end

    def failure = failures.first

    # Plain, Marshal-able data for the reporters.
    def metadata
      @metadata ||= {}
    end

    def metadata? = defined?(@metadata)

    def time_it
      started = Minitest.clock_time
      yield
    ensure
      self.time = Minitest.clock_time - started
    end

    %i[run passed? result_code skipped?].each do |name|
      define_method(name) { raise NotImplementedError, 'subclass responsibility' }
    end

    if Minitest.legacy_api?
      @marshal_warned = false

      class << self
        attr_accessor :marshal_warned
      end

      def marshal_dump
        unless Runnable.marshal_warned
          Runnable.marshal_warned = true
          warn 'Minitest::Runnable#marshal_dump is deprecated. ' \
               "You might be violating internals. From #{caller(1..1).first}"
        end
        [name, failures, assertions, time]
      end

      def marshal_load(state)
        self.name, self.failures, self.assertions, self.time = state
      end
    end
  end
end
