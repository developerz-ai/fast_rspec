# frozen_string_literal: true

require_relative 'support/pools'

# What the system sees of a forked worker.
class WorkerProcessTest < Minitest::Test
  include PoolFixtures

  def setup = (skip 'no forked workers here' unless FORK)

  # `ps` pads it to the length of what was there before.
  def title = IO.popen(['ps', '-ww', '-o', 'args=', '-p', Process.pid.to_s], &:read).strip

  def test_its_title_says_what_it_runs
    titles = fork_run(%w[user_test order_test]) { sleep(0.05) && title }.results

    titles.each { |unit, seen| assert_match(/\Afast_rspec worker [01] - #{unit}\z/, seen) }
    assert_equal 2, titles.size
  end

  def test_it_is_killed_before_its_parent_when_memory_runs_out
    score = '/proc/self/oom_score_adj'
    skip 'Linux only' unless File.exist?(score)
    parent = File.read(score).to_i

    assert_equal [(parent + 300).clamp(..1000)], fork_run([1, 2]) { File.read(score).to_i }.results.values.uniq
  end
end
