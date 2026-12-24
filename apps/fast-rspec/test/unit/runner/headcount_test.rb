# frozen_string_literal: true

require_relative 'support/pools'

# How many workers there are and why, in the words of FAST_RSPEC_DEBUG=1.
class HeadcountTest < Minitest::Test
  Runner = FastRspec::Runner
  CPUS = Runner::Machine.new.processors

  Pool = Data.define(:kind, :size)
  Settings = Struct.new(:workers, :workers_forced?, :divided?, :every_worker)

  def test_the_only_worker
    reasons = [[true, false], [false, true], [false, false]].map do |forced, divided|
      Runner::Headcount.one(Settings.new(1, forced, divided))
    end

    assert_equal ['1 worker, as asked for', '1 worker, as TEST_ENV_NUMBER or PARALLEL_TEST_GROUPS numbers this process',
                  '1 worker, as there is one CPU'], reasons
  end

  def test_a_run_that_is_not_divided
    said = [1, 9].map { |units| Runner::Headcount.of(Pool.new(:serial, 1), units, Settings.new(CPUS)) }

    assert_equal ['1 worker, as there is nothing to divide', '1 worker, as the suite was too short last time'], said
  end

  def test_what_limits_the_number_of_workers
    said = {
      [:fork, 3, 50, Settings.new(3, true)] => '3 workers (processes), as asked for',
      [:thread, 2, 2, Settings.new(3, true)] => '2 workers (threads), one for each part of the suite',
      [:fork, CPUS, 50, Settings.new(CPUS)] => "up to #{CPUS} workers (processes), one for each CPU",
      [:fork, 2, 50, Settings.new(CPUS + 2)] => 'up to 2 workers (processes), as there is memory for no more',
      [:fork, CPUS + 1, 50, Settings.new(CPUS + 1)] =>
        "up to #{CPUS + 1} workers (processes), as the project allows no more",
      [:fork, 4, 2, Settings.new(4, true, false, true)] => '4 workers (processes), as each has something to set up'
    }

    said.each do |(kind, size, units, settings), text|
      assert_equal text, Runner::Headcount.of(Pool.new(kind, size), units, settings)
    end
  end
end
