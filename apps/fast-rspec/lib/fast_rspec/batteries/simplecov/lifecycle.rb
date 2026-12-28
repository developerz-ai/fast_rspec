# frozen_string_literal: true

require 'coverage'

module SimpleCov
  # Starting, collecting and merging: from `SimpleCov.start` to `SimpleCov.result`.
  module Lifecycle
    # `pid` is the process that reports; a forked child must not.
    # `external_at_exit` hands the exit behavior to someone else (Minitest's plugin).
    attr_accessor :running, :pid, :process_start_time, :external_at_exit

    def external_at_exit? = external_at_exit ? true : false

    def start(profile = nil, &)
      return initial_setup(profile, &) if FastRspec::Batteries::SimpleCov::ConfigFiles.only_reading?

      warn_about_start_in_config_file if FastRspec::Batteries::SimpleCov::ConfigFiles.loading?
      FastRspec::Batteries::SimpleCov::Measurement.configured!
      initial_setup(profile, &)
      start_tracking
      install_at_exit_hook
    end

    # Measuring alone: no setup, and nothing at exit.
    def start_tracking
      validate_coverage_criteria!
      FastRspec::Batteries::SimpleCov::ForkTracking.install if enabled_for_subprocesses?
      RunIdentity.prepare

      @result = nil
      self.running = true
      self.pid = Process.pid
      self.process_start_time = Time.now
      FastRspec::Batteries::SimpleCov::Measurement.start(coverage_criteria, eval: coverage_for_eval_enabled?)
    end

    # Merges stored results, typically of several CI jobs, and reports on them. +processes+ is for
    # upstream, which can fork for this.
    def collate(result_filenames, profile = nil, ignore_timeout: true, processes: 1, &) # rubocop:disable Lint/UnusedMethodArgument
      raise ArgumentError, 'There are no reports to be merged' if result_filenames.empty?

      initial_setup(profile, &)
      @result = ResultMerger.merge_and_store(*result_filenames, ignore_timeout: ignore_timeout)
      @collating_result = true
      run_exit_tasks!
    ensure
      @collating_result = false
    end

    def collating_result? = @collating_result ? true : false

    # This run's coverage, merged with other suites' stored results when merging is on.
    def result
      return @result if result?

      process_coverage_result if coverage_running?
      store_and_merge if merging
      @result
    ensure
      self.running = false
    end

    def result? = @result ? true : false

    def clear_result
      @result = nil
    end

    def filtered(files)
      FileList.new(files.reject { |file| filters.any? { |filter| filter.matches?(file) } })
    end

    # Group name => FileList of the groups that have files, with whatever no group claimed under
    # "Ungrouped".
    def grouped(files, groups: self.groups)
      return {} if GroupNames.validate!(groups).empty?

      members = groups.transform_values { |filter| files.select { |file| filter.matches?(file) } }
      claimed = members.values.flatten.to_h { |file| [file, true] }
      members[GroupNames::UNGROUPED] = files.reject { |file| claimed.key?(file) }
      members.reject { |_name, list| list.empty? }.transform_values { |list| FileList.new(list) }
    end

    def load_profile(name) = profiles.load(name)

    def load_adapter(name)
      Deprecation.warn('#load_adapter is deprecated. Use #load_profile instead.')
      load_profile(name)
    end

    # Oneshot lines are lines by the time they are statistics.
    def coverage_statistics_key(criterion) = criterion == :oneshot_line ? :line : criterion

    # Shared by the workers of a run, and each one's own.
    def run_id = RunIdentity.current
    def worker_id = RunIdentity.worker_id

    # What forked children are numbered by.
    def subprocess_serial = @subprocess_serial ||= 0

    def next_subprocess_serial!
      @subprocess_serial = subprocess_serial + 1
    end

    def forked_subprocess? = @forked_subprocess ? true : false

    # Called in the child: it has its own exit to report at.
    def mark_forked_subprocess!
      @forked_subprocess = true
      @at_exit_hook_installed = false
      self.external_at_exit = false
    end

    def install_at_exit_hook
      return if @at_exit_hook_installed

      @at_exit_hook_installed = true
      report_after_minitest if minitest_runs_at_exit? && !forked_subprocess?
      Kernel.at_exit { at_exit_behavior unless external_at_exit? }
    end

    private

    def initial_setup(profile, &block)
      load_profile(profile) if profile
      configure(&block) if block
    end

    # `require 'minitest/autorun'` before SimpleCov.start: exit hooks run last to first, so ours
    # would come before the tests.
    def minitest_runs_at_exit?
      return false unless defined?(::Minitest) && ::Minitest.respond_to?(:after_run)

      ::Minitest.class_variable_defined?(:@@installed_at_exit) && ::Minitest.class_variable_get(:@@installed_at_exit)
    end

    def report_after_minitest
      self.external_at_exit = true
      ::Minitest.after_run { at_exit_behavior }
    end

    def process_coverage_result
      ViewCoverage.compile_unrendered if view_coverage?
      coverage = FastRspec::Batteries::SimpleCov::Measurement.collect
      tracked = UnloadedFiles.tracked - coverage.keys
      # Merging adds them later: another suite's result may have loaded them.
      unloaded = merging ? {} : UnloadedFiles.simulate(tracked)
      @result = Result.new(coverage.merge(unloaded), not_loaded_files: unloaded.keys, tracked_files: tracked,
                                                     run_id: RunIdentity.current, worker_id: RunIdentity.worker_id,
                                                     report: !merging)
    end

    def store_and_merge
      ResultMerger.store_result(@result) if result?
      return unless merge_finalization_owner?

      wait_for_other_processes
      @result = ResultMerger.merged_result
    end

    def warn_about_start_in_config_file
      return if @config_file_start_warned

      @config_file_start_warned = true
      warn '[DEPRECATION] Calling `SimpleCov.start` from `.simplecov` is deprecated and will be removed in a ' \
           'future release. `.simplecov` should contain configuration only; move the `SimpleCov.start` call into ' \
           'your `spec_helper.rb` / `test_helper.rb`. Coverage tracking still begins for backward compatibility, ' \
           'but a future release will require the explicit `SimpleCov.start` from a test helper. ' \
           'See https://github.com/simplecov-ruby/simplecov/issues/581.'
    end
  end
end
