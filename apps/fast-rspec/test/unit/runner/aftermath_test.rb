# frozen_string_literal: true

require 'test_helper'

# What a parallel run says at its end, for either frontend.
class AftermathTest < Minitest::Test
  Aftermath = FastRspec::Runner::Aftermath
  Clash = Struct.new(:id, :failure, :ran)

  Verdicts = Struct.new(:clashes, :confirmed, :unconfirmed, :remembered?, :directory_to_keep) do
    def confirmed?(unit) = confirmed.include?(unit)
  end

  # Upstream's summary says how to run it.
  def test_nothing_about_a_failure_that_came_back_alone
    assert_empty Aftermath.first_failure(Verdicts.new([], [2], 0), [1, 2]) { flunk 'nobody needs the command' }
  end

  # It does not say which numbers they were.
  def test_the_command_for_a_failure_with_random_numbers
    lines = Aftermath.first_failure(Verdicts.new([], [2], 0), [2], random: true) { |units| "run #{units}" }

    assert_equal ['The first failure has used random numbers. The command draws the same ones again.', 'run [2]'], lines
  end

  def test_the_command_for_a_failure_that_may_have_been_the_neighbours
    explanation, command = Aftermath.first_failure(Verdicts.new([], [], 0), [1, 2]) { |units| "run #{units}" }

    assert_match(/worker of the first failure.* If it passes, tests in other workers were involved\./, explanation)
    assert_equal 'run [1, 2]', command
  end

  def test_how_many_failed_without_a_second_run
    one, four = [1, 4].map do |count|
      Aftermath.first_failure(Verdicts.new([], [2], count), [2]) { flunk 'the first one is certain' }
    end

    assert_equal ['4 more groups or classes failed and did not run again, alone. What passes with ' \
                  'FAST_RSPEC_WORKERS=1 had to do with tests in other workers.'], four
    assert_match(/\A1 more group or class failed /, one.join)
  end

  def test_what_passed_alone_is_named
    list = [Clash.new('A', 'x', [1]), Clash.new('B', 'y', [2, 3])]
    heading, *names, reasons = clashes(list) { flunk 'the command would repeat A alone' }

    assert_equal ['Failed with other tests around, passed alone:', ['  A: x', '  B: y']], [heading, names]
    assert_match(/share a file.* FAST_RSPEC_WORKERS=1 runs the suite serially\.\z/, reasons)
    assert_empty clashes([])
  end

  # The second run was without them.
  def test_the_command_once_other_tests_had_run_before_it_in_its_worker
    lines = clashes([Clash.new('B', 'y', [2, 3])], remembered: true) { |units| "run #{units}" }

    assert_equal 'Failed with other tests around, passed alone, and will run last from now on:', lines.first
    assert_match(/ tests in other workers were involved; if it fails, tests that ran before it\.\z/, lines[-2])
    assert_equal 'run [2, 3]', lines.last
  end

  def test_what_ci_has_to_keep_for_the_next_run_to_know_of_it
    heading, _name, _reasons, *advice = clashes([Clash.new('A', 'x', [1])], keep: 'tmp/fast_rspec')

    assert_equal 'Failed with other tests around, passed alone:', heading
    assert_equal ['If CI keeps tmp/fast_rspec from run to run, they run last from then on: ' \
                  "#{FastRspec::Runner::Timings::GUIDE}#keep-what-a-run-has-learned"], advice
  end

  private

  def clashes(list, remembered: false, keep: nil, &)
    Aftermath.clashes(Verdicts.new(list, [], 0, remembered, keep), &)
  end
end
