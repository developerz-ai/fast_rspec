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

  # Minitest::TestTask loads the files in another order every time, and an object is somewhere else in every process.
  # Two classes have tests in two files each, some share a name, and nothing tells the two that `twin` makes apart.
  ANY_ORDER = <<~'RUBY'
    require 'fast_rspec/minitest/pool/planner'
    module Shared; %w[a b].each { |name| define_method("test_#{name}") {} }; end
    def twin(mark) = describe('Twin') { include Shared; define_singleton_method(:mark) { mark } }
    files = {
      'a_test.rb' => "class Both < Minitest::Test; def test_a = nil; end; class One < Both; def test_1 = nil; end
                      describe('Order') { it('a') {} }; describe('Order') { it('b') {}; it('c') {} }; twin('A')",
      'b_test.rb' => "class Both < Minitest::Test; def test_b = nil; end; class One < Both; def test_2 = nil; end
                      describe('Order') { it('d') {} }; twin('B')",
      'c_test.rb' => "3.times { |n| describe(Object.new) { it(n) {} } }; describe('Order') { 60.times { |n| it(n) {} } }"
    }
    files.to_a.rotate(ENV['FIRST'].to_i).each { |name, code| File.write(name, code) && load("./#{name}") }
    Minitest.seed = 1
    (1..4).each do |number|
      part = FastRspec::Runner::Partition.new("#{number}/4")
      FastRspec::MinitestPool::Planner.new({}).units_of(part, Minitest::Runnable.runnables).each do |unit|
        mark = unit.klass.respond_to?(:mark) ? "Twin #{unit.klass.mark}" : unit.id
        warn unit.names.map { |name| "#{number}: #{mark} #{name}" }
      end
    end
    Minitest::Runnable.runnables.clear
  RUBY

  def test_every_machine_has_the_same_plan_in_whatever_order_it_loads_the_files
    first, *others = %w[0 1 2].map { |file| MinitestRuns.suite(ANY_ORDER, env: { 'FIRST' => file }).err.lines.sort }
    tests = first.grep(/^\d: /)

    assert_equal [first, first], others
    assert_equal [77, 77], [tests.size, tests.uniq { |line| line.sub(/^\d/, '') }.size]
    assert_equal 1, tests.grep(/ Twin /).uniq { |line| line[/^\d/] }.size
  end

  # In whichever part it is: with one test each, the first class would be for part 1 of 3 and the second for 2.
  RUNS_IN_A_RUN = <<~RUBY
    class Long < Minitest::Test; 60.times { |n| define_method("test_\#{n}") {} }; end
    class Outer < Minitest::Test
      def test_runs_in_a_run
        all = Minitest::Runnable.runnables.dup
        inner = %w[A B].map { |name| Class.new(Minitest::Test) { define_method(:test_it) { warn "inner \#{name}" } } }
        Minitest::Runnable.runnables.replace(inner)
        Minitest.run(['--quiet'])
        Minitest::Runnable.runnables.replace(all)
        Long.run_suite(count = Minitest::StatisticsReporter.new(StringIO.new, {}).tap(&:start))
        warn "Long has \#{count.count}"
      end
    end
  RUBY

  def test_a_run_that_a_test_starts_is_not_divided
    [0, 3].each do |workers|
      runs = (1..3).map do |number|
        MinitestRuns.suite(RUNS_IN_A_RUN, workers: workers, env: { 'FAST_RSPEC_PARTITION' => "#{number}/3" })
      end

      said = runs.flat_map { |run| run.err.scan(/inner .|Long has \d+/) }

      assert_equal ['Long has 60', 'inner A', 'inner B'], said.sort, runs.map { |run| run.err + run.out }.join
    end
  end

  # A slice of a worker has positions among the tests that this machine has of the class.
  def test_the_command_for_a_failure_in_a_divided_class_repeats_what_the_worker_ran
    env = { 'FAILS' => '7', 'FAST_RSPEC_CONFIRM' => '0' }
    first = (1..5).lazy.map { |number| part(number, **env) }.find { |run| !run.success? }
    command = first.out[/^Reproduce: .*$/]
    variables = command.scan(/(FAST_RSPEC_\w+)='?([^ ']+)/).to_h
    again = MinitestRuns.suite(CLASSES, '--seed', command[/SEED=(\d+)/, 1], env: { **variables, 'FAILS' => '7' })
    ran = of_the_worker(again)

    assert_match(%r{\A\d/5\z}, variables['FAST_RSPEC_PARTITION'])
    assert_operator ran.size, :>, 1
    # Threads share the tests of a class that asks for it, in an order that no command can repeat.
    assert_equal of_the_worker(first).last(ran.size), ran if Process.respond_to?(:fork)
  end

  # Up to the failure. A thread may have run other tests before.
  def of_the_worker(run)
    worker = run.err.scan(/^ran (\S+) Threaded 7$/).flatten.last
    own = run.err.scan(/^ran #{worker} (\w+ \d+)$/).flatten
    own.take(own.rindex('Threaded 7') + 1)
  end
end
