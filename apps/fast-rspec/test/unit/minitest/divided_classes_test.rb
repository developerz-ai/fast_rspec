# frozen_string_literal: true

require 'test_helper'
require_relative 'support/runs'

# Classes that are too long for one of several machines.
class MinitestDividedClassesTest < Minitest::Test
  # Many tests, ones that may run at the same time, and ones that count on those before them. Freed does so on a
  # single core only.
  CLASSES = <<~RUBY
    WORKER = -> { "\#{Process.pid}-\#{Thread.current.object_id}" }
    class Many < Minitest::Test
      60.times { |n| define_method("test_\#{n}") { warn "ran \#{WORKER.call} Many \#{n}" } }
    end
    class Threaded < Minitest::Test
      parallelize_me!
      60.times do |n|
        define_method("test_\#{n}") { warn("ran \#{WORKER.call} Threaded \#{n}") || refute_equal(ENV['FAILS'], n.to_s) }
      end
    end
    class Ordered < Minitest::Test
      i_suck_and_my_tests_are_order_dependent!
      60.times { |n| define_method("test_\#{n + 100}") { warn "ran \#{WORKER.call} Ordered \#{n}" } }
    end
    class Fixed < Minitest::Test; i_suck_and_my_tests_are_order_dependent!; end
    class Freed < Fixed
      parallelize_me!
      60.times { |n| define_method("test_\#{n + 100}") { warn "ran \#{WORKER.call} Freed \#{n}" } }
    end
    class Few < Minitest::Test; 3.times { |n| define_method("test_\#{n}") { warn "ran 0 Few \#{n}" } }; end
  RUBY
  # What a machine with a single core has: then `parallelize_me!` does nothing.
  ONE_CORE = "Minitest.parallel_executor = nil\n"

  def tests(run) = run.err.scan(/^ran \S+ (\w+ \d+)$/).flatten

  def part(number, **env)
    env = { 'FAST_RSPEC_PARTITION' => "#{number}/5", **env }
    MinitestRuns.suite(CLASSES, '--seed', number.to_s, workers: 3, env: env)
  end

  # Whatever the machine is like and whichever seed it has.
  def test_every_test_runs_in_one_part_and_those_that_need_each_other_stay_together
    one_core = MinitestRuns.suite(ONE_CORE + CLASSES, env: { 'FAST_RSPEC_PARTITION' => '1/5' })
    ran = [one_core, *(2..5).map { |number| part(number) }].map { |run| tests(run) }
    machines = %w[Many Threaded Ordered].map { |name| ran.count { |all| all.grep(/#{name}/).any? } }

    assert_equal [243, 243], [ran.sum(&:size), ran.flatten.uniq.size]
    assert_equal((0...60).map { |n| "Ordered #{n}" }, ran.flatten.grep(/Ordered/))
    assert_equal([true, true, false], machines.map { |count| count > 1 })
  end

  # A slice of a worker has positions among the tests that this machine has of the class.
  def test_the_command_for_a_failure_in_a_divided_class_repeats_what_the_worker_ran
    first = (1..5).lazy.map { |number| part(number, 'FAILS' => '7') }.find { |run| !run.success? }
    command = first.out[/^Reproduce: .*$/]
    variables = command.scan(/(FAST_RSPEC_\w+)='?([^ ']+)/).to_h
    again = MinitestRuns.suite(CLASSES, '--seed', command[/SEED=(\d+)/, 1], env: { **variables, 'FAILS' => '7' })
    ran = of_the_worker(again)

    assert_match(%r{\A\d/5\z}, variables['FAST_RSPEC_PARTITION'])
    assert_equal of_the_worker(first).last(ran.size), ran
    assert_operator ran.size, :>, 1
  end

  # Up to the failure. That ran again alone, and the command is for this second time. A thread may have run
  # other tests before.
  def of_the_worker(run)
    worker = run.err.scan(/^ran (\S+) Threaded 7$/).flatten.last
    own = run.err.scan(/^ran #{worker} (\w+ \d+)$/).flatten
    own.take(own.rindex('Threaded 7') + 1)
  end
end
