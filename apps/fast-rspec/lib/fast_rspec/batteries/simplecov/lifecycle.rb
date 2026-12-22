# frozen_string_literal: true

require 'coverage'

module SimpleCov
  # Starting, collecting and merging: from `SimpleCov.start` to `SimpleCov.result`.
  module Lifecycle
    # `pid` is the process that reports; a forked child must not.
    # `external_at_exit` hands the exit behavior to someone else (Minitest's plugin).
    attr_accessor :running, :pid, :external_at_exit
    alias external_at_exit? external_at_exit

    def start(profile = nil, &)
      FastRspec::Batteries::SimpleCov::Measurement.configured!
      initial_setup(profile, &)
      FastRspec::Batteries::SimpleCov::ForkTracking.install if enabled_for_subprocesses?
      make_parallel_tests_available

      @result = nil
      self.pid = Process.pid
      start_coverage_measurement
    end

    # Merges stored results, typically of several CI jobs, and reports on them.
    def collate(result_filenames, profile = nil, ignore_timeout: true, &)
      raise 'There are no reports to be merged' if result_filenames.empty?

      initial_setup(profile, &)
      @result = ResultMerger.merge_and_store(*result_filenames, ignore_timeout: ignore_timeout)
      run_exit_tasks!
    end

    # This run's coverage, merged with other suites' stored results when use_merging is on.
    def result
      return @result if result?

      process_coverage_result if running
      if use_merging
        wait_for_other_processes
        ResultMerger.store_result(@result) if result?
        @result = ResultMerger.merged_result
      end
      @result
    ensure
      self.running = false
    end

    def result?
      defined?(@result) && @result
    end

    def clear_result
      @result = nil
    end

    def filtered(files)
      FileList.new(files.reject { |file| filters.any? { |filter| filter.matches?(file) } })
    end

    # Group name => FileList, with whatever no group claimed under "Ungrouped".
    def grouped(files)
      return {} if groups.empty?

      members = groups.transform_values { |filter| files.select { |file| filter.matches?(file) } }
      claimed = members.values.flatten.to_h { |file| [file, true] }
      others = files.reject { |file| claimed.key?(file) }
      members['Ungrouped'] = others unless others.empty?
      members.transform_values { |list| FileList.new(list) }
    end

    def load_profile(name) = profiles.load(name)

    def load_adapter(name)
      warn "#{caller(1..1).first}: [DEPRECATION] #load_adapter is deprecated. Use #load_profile instead."
      load_profile(name)
    end

    # Under parallel_tests only the last process reports.
    def final_result_process?
      !defined?(::ParallelTests) || !ENV['TEST_ENV_NUMBER'] || ::ParallelTests.last_process?
    end

    def wait_for_other_processes
      return unless defined?(::ParallelTests) && final_result_process?

      ::ParallelTests.wait_for_other_processes_to_finish
    end

    private

    def initial_setup(profile, &block)
      load_profile(profile) if profile
      configure(&block) if block
      self.running = true
    end

    def start_coverage_measurement
      FastRspec::Batteries::SimpleCov::Measurement.start(coverage_criteria, eval: coverage_for_eval_enabled?)
    end

    def process_coverage_result
      raw = FastRspec::Batteries::SimpleCov::Measurement.collect
      @result = Result.new(add_not_loaded_files(raw))
    end

    # Tracked files nothing loaded count as fully missed.
    def add_not_loaded_files(result)
      return result unless tracked_files

      missing = Dir[tracked_files].map { |file| File.expand_path(file) }.reject { |path| result.key?(path) }
      result.merge(missing.to_h { |path| [path, SimulateCoverage.call(path)] })
    end

    def make_parallel_tests_available
      return if defined?(::ParallelTests)
      return unless ENV['TEST_ENV_NUMBER'] && ENV['PARALLEL_TEST_GROUPS']

      require 'parallel_tests'
    rescue LoadError
      warn 'SimpleCov guessed you were running inside parallel tests but couldn\'t load it. ' \
           'Please file a bug report with us!'
    end
  end
end
