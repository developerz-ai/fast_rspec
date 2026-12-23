# frozen_string_literal: true

module FastRspec
  module Runner
    # The part of the suite for this job, on CI systems that start a job several times and number the
    # copies. For who asks for it, as a project may divide its suite by these numbers in some other way.
    module ParallelJob
      # A variable that only this system sets, those with the number of the job and of all jobs, and the
      # first number. Heroku's have the same names as GitLab's, and another first number.
      SYSTEMS = {
        'GITLAB_CI' => ['CI_NODE_INDEX', 'CI_NODE_TOTAL', 1],
        'CIRCLECI' => ['CIRCLE_NODE_INDEX', 'CIRCLE_NODE_TOTAL', 0],
        'BUILDKITE' => ['BUILDKITE_PARALLEL_JOB', 'BUILDKITE_PARALLEL_JOB_COUNT', 0],
        'SEMAPHORE' => ['SEMAPHORE_JOB_INDEX', 'SEMAPHORE_JOB_COUNT', 1],
        'TF_BUILD' => ['SYSTEM_JOBPOSITIONINPHASE', 'SYSTEM_TOTALJOBSINPHASE', 1],
        'BITBUCKET_BUILD_NUMBER' => ['BITBUCKET_PARALLEL_STEP', 'BITBUCKET_PARALLEL_STEP_COUNT', 0],
        'HEROKU_TEST_RUN_ID' => ['CI_NODE_INDEX', 'CI_NODE_TOTAL', 0]
      }.freeze

      GITHUB = <<~TEXT
        GitHub Actions does not number the jobs of a matrix. Put this into the job, and leave out `auto`:

            strategy:
              fail-fast: false
              matrix:
                part: [1/4, 2/4, 3/4, 4/4]
            env:
              FAST_RSPEC_PARTITION: ${{ matrix.part }}
      TEXT

      class << self
        # As in `2/5`, or nil.
        def part(variables = ENV)
          index, total, first = system(variables)
          index, total = variables.values_at(index, total) if index
          return unless [index, total].all?(/\A\d+\z/)

          "#{index.to_i - first + 1}/#{total}"
        end

        # Why there is none.
        def help(variables = ENV)
          return GITHUB if variables.key?('GITHUB_ACTIONS')

          index, total = system(variables)
          return "nothing here says which part `auto` is. Name it, as in #{Partition::VARIABLE}=2/5" unless index

          "`auto` goes by #{index} and #{total}, and they are not both numbers: this job is not one of several"
        end

        private

        def system(variables) = SYSTEMS.find { |name, _| variables.key?(name) }&.last
      end
    end
  end
end
