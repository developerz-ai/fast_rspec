# frozen_string_literal: true

module SimpleCov
  module Configuration
    # Several processes and suites, one report.
    module Merging
      attr_writer :parallel_tests

      # Whether children made with fork are measured too.
      def merge_subprocesses(value = nil)
        self.merge_subprocesses = value unless value.nil?
        enabled_for_subprocesses?
      end

      def merge_subprocesses=(value)
        @enable_for_subprocesses = value || false
      end

      def enabled_for_subprocesses? = @enable_for_subprocesses ? true : false

      def enable_for_subprocesses(value = nil)
        Deprecation.replaced('enable_for_subprocesses',
                             '`SimpleCov.merge_subprocesses` (same value, same behavior)')
        merge_subprocesses(value)
      end

      # true and false decide whether parallel_tests is loaded; nil finds out.
      def parallel_tests(*value)
        self.parallel_tests = value.first unless value.empty?
        @parallel_tests
      end

      def merging(use = nil)
        self.merging = use unless use.nil?
        @use_merging != false
      end

      def merging=(use)
        @use_merging = use
      end

      def use_merging(use = nil)
        Deprecation.replaced('use_merging', '`SimpleCov.merging` (same value, same behavior)')
        merging(use)
      end

      # Whether this run waits for the other workers and reports for all. false leaves that to a
      # later SimpleCov.collate, and so does a worker that stores its result in a place of its own.
      def finalize_merge(*value)
        self.finalize_merge = value.first unless value.empty?
        return @finalize_merge if defined?(@finalize_merge)
        return true unless stores_apart?

        warn_about_inferred_finalize_merge
        false
      end

      def finalize_merge=(value)
        @finalize_merge = value
      end

      def finalize_merge? = finalize_merge

      def merge_finalization_owner?
        ::SimpleCov.collating_result? || (finalize_merge? && ::SimpleCov.final_result_process?)
      end

      # Seconds a stored result stays mergeable.
      def merge_timeout(seconds = nil)
        self.merge_timeout = seconds
        env_merge_timeout || @merge_timeout || 600
      end

      def merge_timeout=(seconds)
        @merge_timeout = seconds if seconds.is_a?(Integer)
      end

      def env_merge_timeout
        value = ENV.fetch('SIMPLECOV_MERGE_TIMEOUT', '')
        value.to_i if value.match?(/\A\d+\z/)
      end

      # Seconds the reporting worker waits for the others.
      def parallel_wait_timeout(seconds = nil)
        self.parallel_wait_timeout = seconds
        @parallel_wait_timeout ||= 60
      end

      def parallel_wait_timeout=(seconds)
        @parallel_wait_timeout = seconds if seconds.is_a?(Integer)
      end

      private

      def stores_apart?
        return false unless merging && (ENV.key?('TEST_ENV_NUMBER') || ENV.key?('PARALLEL_TEST_GROUPS'))
        return false unless (ParallelAdapters.current&.expected_worker_count || 1) > 1

        (@coverage_path_chosen || @coverage_dir_chosen) && coverage_path != File.expand_path('coverage', root)
      end

      def warn_about_inferred_finalize_merge
        return if @finalize_merge_inference_warned || !print_errors

        @finalize_merge_inference_warned = true
        warn Color.colorize(
          'SimpleCov inferred `finalize_merge false` because this parallel worker is merging into a custom ' \
          'coverage destination. Set `SimpleCov.finalize_merge false` to keep external collation ownership, or ' \
          '`SimpleCov.finalize_merge true` if this worker should wait, merge, format, enforce thresholds, and ' \
          'write `.last_run.json`. See ' \
          'https://github.com/simplecov-ruby/simplecov#merge-finalization-ownership.', :yellow
        )
      end
    end
  end
end
