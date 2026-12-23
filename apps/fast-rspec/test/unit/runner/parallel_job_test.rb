# frozen_string_literal: true

require 'test_helper'

class ParallelJobTest < Minitest::Test
  Job = FastRspec::Runner::ParallelJob

  # The last of three jobs, in the numbers of each system.
  LAST = {
    '3/3' => [
      { 'GITLAB_CI' => 'true', 'CI_NODE_INDEX' => '3', 'CI_NODE_TOTAL' => '3' },
      { 'CIRCLECI' => 'true', 'CIRCLE_NODE_INDEX' => '2', 'CIRCLE_NODE_TOTAL' => '3' },
      { 'BUILDKITE' => 'true', 'BUILDKITE_PARALLEL_JOB' => '2', 'BUILDKITE_PARALLEL_JOB_COUNT' => '3' },
      { 'SEMAPHORE' => 'true', 'SEMAPHORE_JOB_INDEX' => '3', 'SEMAPHORE_JOB_COUNT' => '3' },
      { 'TF_BUILD' => 'True', 'SYSTEM_JOBPOSITIONINPHASE' => '3', 'SYSTEM_TOTALJOBSINPHASE' => '3' },
      { 'BITBUCKET_BUILD_NUMBER' => '7', 'BITBUCKET_PARALLEL_STEP' => '2', 'BITBUCKET_PARALLEL_STEP_COUNT' => '3' },
      { 'HEROKU_TEST_RUN_ID' => 'x', 'CI_NODE_INDEX' => '2', 'CI_NODE_TOTAL' => '3' }
    ]
  }.freeze

  def test_each_system_counts_in_its_own_way
    LAST.each do |part, systems|
      assert_equal(systems.map { part }, systems.map { |variables| Job.part(variables) })
    end
  end

  # Not a full run by mistake: nobody would notice that all machines run the same.
  def test_what_is_not_numbered_is_no_part
    single = { 'GITLAB_CI' => 'true', 'CI_NODE_TOTAL' => '1' }
    unknown = { 'CI_NODE_INDEX' => '1', 'CI_NODE_TOTAL' => '3' }

    assert_equal([nil, nil], [single, unknown].map { |variables| Job.part(variables) })
    assert_includes Job.help(single), 'CI_NODE_INDEX'
    assert_includes Job.help(unknown), 'FAST_RSPEC_PARTITION=2/5'
  end

  # A blank number would be the first part on each of the machines, with all others left out.
  def test_a_number_that_is_none_is_no_part
    circle = { 'CIRCLECI' => 'true', 'CIRCLE_NODE_INDEX' => '2', 'CIRCLE_NODE_TOTAL' => '3' }
    broken = [{ 'CIRCLE_NODE_INDEX' => '' }, { 'CIRCLE_NODE_INDEX' => 'x' }, { 'CIRCLE_NODE_TOTAL' => '' }]

    assert_equal([nil], broken.map { |variables| Job.part(circle.merge(variables)) }.uniq)
  end

  def test_github_actions_gets_the_lines_to_paste
    help = Job.help('GITHUB_ACTIONS' => 'true')

    assert_includes help, 'part: [1/4, 2/4, 3/4, 4/4]'
    assert_includes help, 'FAST_RSPEC_PARTITION: ${{ matrix.part }}'
  end
end
