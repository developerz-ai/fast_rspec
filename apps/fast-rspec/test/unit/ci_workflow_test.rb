# frozen_string_literal: true

require 'test_helper'
require 'yaml'

# What a workflow can get wrong while every check stays green.
class CIWorkflowTest < Minitest::Test
  WORKFLOWS = Dir[File.expand_path('../../../../.github/workflows/*.yml', __dir__)]
              .to_h { |path| [File.basename(path), YAML.load_file(path)] }.freeze
  CI = WORKFLOWS.fetch('ci.yml').fetch('jobs').freeze

  # A part missing from the matrix would be a part of the suite that nobody runs. Those of the unit tests and of the
  # oracles come from bin/changed: changed_test.rb.
  def test_the_parts_of_the_command_line_suite_add_up
    parts = CI.dig('command-line', 'strategy', 'matrix', 'include').filter_map { |leg| leg['part'] }

    assert_equal (1..parts.size).map { |number| "#{number}/#{parts.size}" }, parts
  end

  # The one check that a pull request needs. A job that it does not look at could fail unseen.
  def test_ci_ok_waits_for_every_job_and_looks_at_each
    jobs = CI.keys - %w[ci-ok]
    step = CI.dig('ci-ok', 'steps', 0)

    assert_equal jobs, CI.dig('ci-ok', 'needs')
    assert_equal jobs, step['env'].values.join(' ').scan(/needs\.([a-z-]+)\.result/).flatten
    step['env'].each_key { |name| assert_includes step['run'].lines.drop(1).join, "\"$#{name}\"" }
  end

  # The default is six hours, for a test that hangs.
  def test_every_job_has_a_limit
    each_job { |name, job| assert job.key?('timeout-minutes') || job.key?('uses'), "#{name} has no timeout-minutes" }
  end

  # Whoever owns a tag can move it.
  def test_every_action_is_pinned_to_a_commit
    each_job do |name, job|
      [job, *job['steps']].filter_map { |step| step['uses'] }.each do |action|
        assert_match(%r{\A\./|@\h{40}\z}, action, name)
      end
    end
  end

  private

  def each_job
    WORKFLOWS.each { |file, workflow| workflow['jobs'].each { |name, job| yield "#{file}: #{name}", job } }
  end
end
