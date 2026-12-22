# frozen_string_literal: true

require 'coverage'
require 'fast_rspec/detect'

module FastRspec
  module Batteries
    module SimpleCov
      # The only place that talks to Ruby's Coverage in the reporting process.
      module Measurement
        MODES = { line: :lines, branch: :branches, method: :methods }.freeze
        EVAL_TOO_LATE = 'SimpleCov: FAST_RSPEC_COVERAGE started coverage before enable_coverage_for_eval ' \
                        'was set, so eval is not measured. Set it in .simplecov to measure eval.'

        class << self
          def start(criteria, eval: false)
            WorkerCoverage.install
            if Coverage.running?
              warn EVAL_TOO_LATE if eval && @early
              return
            end

            modes = MODES.values_at(*criteria).select { |mode| Coverage.supported?(mode) }
            options = modes.to_h { |mode| [mode, true] }
            options[:eval] = true if eval
            Coverage.start(**options)
          end

          # Measures before anyone configured SimpleCov. Every mode is on because the user's
          # `SimpleCov.start` may still ask for any. If it never comes, a default profile applies.
          # Not eval: it would count code in heredocs that a run without it leaves irrelevant.
          def start_early
            @needs_profile = true
            @early = true
            start(MODES.keys)
          end

          def configured!
            @configured = true
            @needs_profile = false
          end

          def configured? = @configured ? true : false

          # Coverage of the project's files by this process and all its pool workers.
          def collect
            apply_default_profile if @needs_profile
            only_enabled(WorkerCoverage.merge_into(project_files(Coverage.result)))
          end

          # Filtered before anything is built: a bundle has far more files than the project.
          def project_files(raw)
            ::SimpleCov::ResultAdapter.call(::SimpleCov::UselessResultsRemover.call(raw))
          end

          private

          # Decided at the end: before the app loads there is no Rails to detect.
          def apply_default_profile
            @needs_profile = false
            ::SimpleCov.load_profile(Detect.rails? ? 'rails' : 'test_frameworks')
          end

          def only_enabled(coverage)
            unwanted = []
            unwanted << 'branches' unless ::SimpleCov.coverage_criterion_enabled?(:branch)
            unwanted << 'methods' unless ::SimpleCov.coverage_criterion_enabled?(:method)
            coverage.transform_values { |modes| modes.except(*unwanted) }
          end
        end
      end
    end
  end
end
