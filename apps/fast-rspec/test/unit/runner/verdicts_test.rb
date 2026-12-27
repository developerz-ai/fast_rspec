# frozen_string_literal: true

require_relative 'support/pools'

# Which of a unit's results counts, on every kind of pool.
class VerdictsTest < Minitest::Test
  include PoolFixtures

  Runner = FastRspec::Runner

  # Work whose first run of each unit in `failing` fails, for the block of a Driver.
  class Once
    def initialize(failing, &again)
      @failing = failing
      @again = again || -> { :ok }
      @dir = Dir.mktmpdir
      Minitest.after_run { FileUtils.rm_rf(@dir) }
    end

    # How often the unit has run.
    def runs(unit) = Dir["#{@dir}/#{unit}.*"].size

    def to_proc
      lambda do |unit|
        FileUtils.touch("#{@dir}/#{unit}.#{runs(unit)}")
        @failing.include?(unit) && runs(unit) == 1 ? :failed : @again.call
      end
    end
  end

  def test_the_result_of_a_run_alone_counts
    each_pool do |pool|
      work = Once.new([2, 5, 9])
      driver = run_pool(pool, Driver.new((1..12).to_a, &work))

      assert_equal (1..12).to_h { |n| [n, :ok] }, driver.results.sort.to_h
      assert_equal([[2, false], [5, false], [9, false]], driver.failures.sort)
      assert_equal(['2 failed', '5 failed', '9 failed'], pool.verdicts.clashes.map(&:failure))
    end
  end

  def test_a_second_run_has_a_worker_of_its_own
    each_pool do |pool|
      boots = Thread::Queue.new
      driver = Driver.new((1..8).to_a, &Once.new((1..8).to_a) { [Process.pid, Runner.worker_id] })
      driver.define_singleton_method(:boot) { |id| super(id).tap { boots << id } }
      run_pool(pool, driver)
      processes, ids = driver.results.values.transpose

      assert_equal [0], ids.uniq
      pool.is_a?(Runner::ForkPool) ? assert_equal(8, processes.uniq.size) : assert_equal(3 + 8, boots.size)
    end
  end

  def test_a_second_run_has_nobody_beside_it
    each_pool do |pool|
      Dir.mktmpdir do |dir|
        alone = -> { Tempfile.create('running', dir) { sleep(0.02) && Dir.children(dir).size } }
        driver = run_pool(pool, Driver.new((1..9).to_a, &Once.new([1, 2, 3, 9], &alone)))

        assert_equal [1], driver.results.values_at(1, 2, 3, 9).uniq
      end
    end
  end

  def test_what_fails_again_has_failed
    each_pool do |pool|
      with_attempts do |attempt|
        driver = run_pool(pool, Driver.new([1, 2, 3, 4]) { |n| n == 3 ? attempt.call && :failed : :ok })

        assert_equal [:failed, 2], [driver.results[3], attempt.call - 1]
        assert_equal([false, true], driver.units.values_at(1, 2).map { |unit| pool.verdicts.confirmed?(unit) })
      end
    end
  end

  # Whether the unit raises, ends its thread or takes its process with it.
  def test_a_unit_without_a_result_gets_a_second_run
    ways = [-> { raise 'boom' }, -> { Thread.exit }]
    ways << -> { exit!(3) if Process.pid != @parent } if FORK
    @parent = Process.pid
    each_pool do |pool|
      ways.each do |failure|
        with_attempts do |attempt|
          driver = run_pool(pool, Driver.new([1, 2, 3]) { |n| n == 2 && attempt.call == 1 ? failure.call : :ok })

          assert_equal [1, 2, 3], driver.results.keys.sort
          assert_empty driver.crashes
        end
      end
    end
  end

  # However long they take, as time is another reason to give up: on a busy machine five workers can take 3 s to start.
  def test_after_five_in_a_row_the_rest_have_failed_for_good
    original = Runner::Verdicts.method(:new)
    timeless = ->(*args) { original.call(*args).tap { |verdicts| verdicts.define_singleton_method(:clock) { 0.0 } } }
    each_pool do |pool|
      with_attempts do |attempt|
        driver = Runner::Verdicts.stub(:new, timeless) do
          run_pool(pool, Driver.new((1..30).to_a) { attempt.call && :failed })
        end

        assert_equal [30, 30 + Runner::Verdicts::ENOUGH], [driver.results.size, attempt.call - 1]
        assert_equal 30 - Runner::Verdicts::ENOUGH, pool.verdicts.unconfirmed
      end
    end
  end

  # It shows that the others may owe their failure to their neighbours, too.
  def test_one_that_passes_gives_the_others_another_chance
    verdicts = verdicts_of(12)
    12.times { |index| verdicts.take(answer(index)) }
    verdicts.run_again { |index| verdicts.take(answer(index, failed: index % 4 != 3)) }

    assert_equal [%w[3 7 11], 0], [verdicts.clashes.map(&:id), verdicts.unconfirmed]
  end

  # Else each of them would still get a worker, only to have it told to leave.
  def test_after_an_interrupt_nothing_runs_again
    verdicts = verdicts_of(3)
    3.times { |index| verdicts.take(answer(index)) }
    order = []
    verdicts.run_again do |index|
      order << index
      verdicts.interrupted
      verdicts.take(answer(index, cut_short: true))
    end

    assert_equal [[0], 3, []], [order, verdicts.unconfirmed, verdicts.clashes]
  end

  # What the worker runs after it has nothing to do with it.
  def test_a_clash_names_what_its_worker_had_run_by_then
    verdicts = verdicts_of(3)
    first = answer(1).tap { |answer| answer.worker.history.unshift(0) }
    verdicts.take(first)
    first.worker.history << 2
    verdicts.run_again { |index| verdicts.take(answer(index, failed: false)) }

    assert_equal [[0, 1]], verdicts.clashes.map(&:ran)
  end

  # In a suite with as many known failures as that, a new one may still be a false alarm.
  def test_what_failed_the_last_time_runs_again_last
    verdicts = verdicts_of(8, failed: [*0..5])
    8.times { |index| verdicts.take(answer(index)) }
    order = []
    verdicts.run_again { |index| (order << index) && verdicts.take(answer(index, failed: index != 7)) }

    assert_equal [6, 7, 0, 1, 2, 3, 4], order
  end

  # Or one that takes long, and fails again, would leave no patience for any of them.
  def test_quick_ones_run_again_first
    verdicts = verdicts_of(4)
    now = 100.0
    verdicts.define_singleton_method(:clock) { now }
    4.times { |index| verdicts.take(answer(index, seconds: index.zero? ? 60.0 : 1.0 / (index + 1))) }
    order = []
    verdicts.run_again do |index|
      order << index
      now += index.zero? ? 60 : 1
      verdicts.take(answer(index, failed: index.zero?))
    end

    assert_equal [[1, 2, 3, 0], %w[1 2 3], 0], [order, verdicts.clashes.map(&:id), verdicts.unconfirmed]
  end

  def test_long_failures_are_given_up_sooner
    verdicts = verdicts_of(4)
    4.times { |index| verdicts.take(answer(index, seconds: Runner::Verdicts::GRACE * 2)) }
    _out, err = capture_io { verdicts.run_again { |index| verdicts.take(answer(index)) } }

    assert_match(/\A\nfast_rspec: failures in 4 test classes or groups, /, err) # and not at the end of a row of dots
    assert_equal([[0], 3], [4.times.select { |unit| verdicts.confirmed?(unit) }, verdicts.unconfirmed])
  end

  # As in a serial run, or already alone: there is nothing that a second run could show.
  def test_a_failure_without_others_around_is_as_certain_as_one_that_came_back
    verdicts = verdicts_of(3)
    3.times { |index| verdicts.take(answer(index, failed: index != 1), final: index < 2) }

    assert_equal([0], 3.times.select { |unit| verdicts.confirmed?(unit) })
  end

  def test_switched_off_the_first_result_counts
    each_pool do |pool|
      with_attempts do |attempt|
        driver = run_pool(pool, Driver.new([1, 2, 3]) { attempt.call && :failed }, confirm: false)

        assert_equal [3, 3, []], [driver.results.size, attempt.call - 1, driver.failures]
      end
    end
  end

  # The end of the run may hang on it.
  def test_a_failure_that_may_end_the_run_is_confirmed_first
    each_pool do |pool|
      work = Once.new([1]) { sleep(0.01) && :failed }
      driver = run_pool(pool, stopping((1..60).to_a, &work))

      assert_equal [[1, true], 2], [driver.failures.min, work.runs(1)]
      assert_operator driver.results.size, :<, 30
    end
  end

  def test_the_run_goes_on_after_a_false_alarm
    each_pool do |pool|
      work = Once.new([2, 30])
      driver = run_pool(pool, stopping((1..60).to_a, &work))

      assert_equal [[*1..60], [:ok]], [driver.results.keys.sort, driver.results.values.uniq]
      assert_equal([[2, true], [30, true]], driver.failures)
    end
  end

  # The first of them has had a worker to itself already.
  def test_exclusive_units_run_again_unless_nothing_ran_before_them
    exclusive = %i[b d]
    each_pool do |pool|
      driver = Driver.new(%i[a b c d], &Once.new(%i[a b d]))
      driver.define_singleton_method(:exclusive?) { |unit| exclusive.include?(unit) }
      run_pool(pool, driver)

      assert_equal %i[a d], driver.failures.map(&:first)
      assert_equal({ a: :ok, b: :failed, c: :ok, d: :ok }, driver.results.sort.to_h)
    end
  end

  # One worker that has run all units before it is what a serial run is.
  def test_a_failure_in_the_only_worker_is_final
    skip unless FORK

    pool = Runner::ForkPool.new(4, all: false)
    driver = run_pool(pool, Driver.new((1..50).to_a, &Once.new([7])), seconds: 0.0001)

    assert_equal [:failed, []], [driver.results[7], driver.failures]
  end

  def test_an_interrupt_reports_what_was_held_back
    each_pool do |pool|
      # In the last unit, and in a second run that is cut short.
      { 2 => :ok, 1 => :cut_short }.each do |last, outcome|
        parent = Process.pid
        interrupt = ->(unit) { sleep(0.2) && unit == last && Process.kill('INT', parent) && sleep(0.2) }
        once = Once.new([1]).to_proc
        driver = Driver.new([1, 2]) { |unit| once.call(unit) == :failed ? :failed : interrupt.call(unit) && outcome }

        assert_raised(Interrupt) { run_pool(pool, driver) }
        assert_equal [:failed, []], [driver.results[1], pool.verdicts.clashes]
      end
    end
  end

  def test_a_worker_that_does_not_start_does_not_hide_the_failure
    each_pool do |pool|
      with_attempts do |boot|
        driver = Driver.new([1, 2]) { |n| n == 1 ? :failed : :ok }
        driver.define_singleton_method(:boot) { |id| boot.call > 2 ? raise('no database') : super(id) }

        _out, err = capture_io { run_pool(pool, driver) }

        assert_equal({ 1 => :failed, 2 => :ok }, driver.results.sort.to_h)
        assert_includes err, 'no database'
      end
    end
  end

  # From the next run on it runs after the others. After so many runs it gets another chance.
  def test_a_clash_is_remembered_for_a_while
    in_logged_project([1, 2, 3, 4]) do |scheduler|
      clash = scheduler.call
      clash.clashed(1)
      pass(clash)
      (Runner::Ledger::APART - 1).times { pass(scheduler.call) }

      assert_equal [[1], [0, 2, 3]], scheduler.call.divide
      assert_empty scheduler.call(confirm: false).divide.first
      pass(scheduler.call)

      assert_empty scheduler.call.divide.first
    end
  end

  # The log has to know how long all of the unit takes, and the patience only pays for a part.
  def test_a_second_run_of_some_tests_only
    verdicts = verdicts_of(3)
    verdicts.driver.define_singleton_method(:held) { |*| 0.0 }
    recorded = []
    verdicts.scheduler.define_singleton_method(:record) { |index, seconds, _notes| recorded << [index, seconds] }
    3.times { |index| verdicts.take(answer(index, seconds: 100.0)) }
    verdicts.run_again { |index| verdicts.take(answer(index, seconds: 0.5)) }

    assert_equal [[0, 100.0], [1, 100.0], [2, 100.0]], recorded
    assert_equal 0, verdicts.unconfirmed
  end

  # What cannot be divided any more is not worth workers.
  def test_only_units_that_can_run_beside_others_call_for_workers
    in_logged_project([1, 2, 3, 4]) do |scheduler|
      clash = scheduler.call
      [0, 1, 2].each { |index| clash.clashed(index) }
      pass(clash)

      work = [scheduler.call, scheduler.call(confirm: false)].map { |run| [run.total.round(3), run.tests_in_total] }

      assert_equal [[0.1, 1], [0.4, 4]], work
    end
  end

  private

  def each_pool(&) = pools.drop(1).each(&)

  # Ends the run after the first failure that is reported.
  def stopping(units, &work)
    Driver.new(units, &work).tap do |driver|
      driver.define_singleton_method(:fail_fast?) { true }
      driver.define_singleton_method(:result) { |*args| super(*args) || (:stop if args[1] == :failed) }
    end
  end

  def verdicts_of(count, failed: [])
    driver = Driver.new([*0...count])
    driver.define_singleton_method(:failed_before?) { |unit| failed.include?(unit) }
    Runner::Verdicts.new(driver, Runner::Scheduler.new(driver, Runner::RuntimeLog.new(nil)))
  end

  def answer(index, failed: true, seconds: 0.0, cut_short: false)
    worker = Struct.new(:history).new([index])
    notes = Runner::Notes.new.tap { |note| note.failed! if failed }
    notes.cut_short! if cut_short
    Runner::Verdicts::Answer.new(index, worker, failed ? :failed : :ok, nil, seconds, notes)
  end

  # Yields what makes the scheduler of another run.
  def in_logged_project(units)
    Dir.mktmpdir do |dir|
      yield lambda { |**options|
        log = Runner::RuntimeLog.new(File.join(dir, 'runtime.log'), root: __dir__)
        Runner::Scheduler.new(Driver.new(units), log, **options)
      }
    end
  end

  def pass(scheduler)
    4.times { |index| scheduler.record(index, 0.1, Runner::Notes.new) }
    scheduler.save
  end
end
