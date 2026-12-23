# frozen_string_literal: true

require 'test_helper'

class StopwatchTest < Minitest::Test
  # A stand-in for the kernel's: every reading says that the thread has waited a minute more.
  class Busy
    def initialize = @waited = 0
    def pread(*) = "1000 #{@waited += 60_000_000_000} 5"
  end

  def stopwatch(scheduler)
    FastRspec::Runner::Stopwatch.new.tap { |watch| watch.instance_variable_set(:@scheduler, scheduler) }
  end

  def test_waiting_for_a_cpu_does_not_count
    timed = stopwatch(Busy.new).time { sleep(0.05) && :done }

    assert_equal [:done, 0.0], timed
  end

  def test_a_test_may_close_the_file
    closed = File.open(File::NULL) { |file| file }
    _result, seconds = stopwatch(closed).time { sleep(0.05) }

    assert_operator seconds, :>=, 0.05
  end
end
