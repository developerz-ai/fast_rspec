# frozen_string_literal: true

require_relative 'support/pools'

class SurroundingsTest < Minitest::Test
  include PoolFixtures

  # Whatever happens here, the tests after it must not notice.
  def setup
    @outside = FastRspec::Runner::Surroundings.new
    ENV['SURROUNDINGS'] = 'before'
    $VERBOSE = false
  end

  def teardown
    @outside.restore
    %w[SURROUNDINGS SURROUNDINGS_ADDED].each { |name| ENV.delete(name) }
  end

  def test_restores_what_was_left_changed
    surroundings = FastRspec::Runner::Surroundings.new
    before = state
    Dir.mktmpdir do |dir|
      Dir.chdir(dir)
      $VERBOSE = true
      $stdout = $stderr = StringIO.new
      ENV.delete('SURROUNDINGS')
      surroundings.restore
    end

    assert_equal before, state
  end

  def test_keeps_variables_that_were_added
    surroundings = FastRspec::Runner::Surroundings.new
    ENV['SURROUNDINGS_ADDED'] = 'by a library'
    surroundings.restore

    assert_equal 'by a library', ENV.fetch('SURROUNDINGS_ADDED')
  end

  def test_leaves_a_directory_that_was_removed
    surroundings = FastRspec::Runner::Surroundings.new
    before = Dir.pwd
    Dir.chdir(gone = Dir.mktmpdir)
    Dir.rmdir(gone)
    surroundings.restore

    assert_equal before, Dir.pwd
  end

  def test_a_directory_that_is_gone_does_not_end_the_run
    Dir.mktmpdir do |dir|
      gone = File.join(dir, 'gone')
      Dir.mkdir(gone)
      Dir.chdir(gone)
      surroundings = FastRspec::Runner::Surroundings.new
      Dir.chdir(dir)
      Dir.rmdir(gone)

      assert_nil surroundings.restore
    ensure
      @outside.restore
    end
  end

  # The second saves what the first has set, and restores it after the first has cleaned up.
  def test_exclusive_units_do_not_find_what_threads_have_left
    [true, false].each do |confirm|
      driver = run_pool(FastRspec::Runner::ThreadPool.new(2), overlapping(alone: -> { globals }), confirm: confirm)

      assert_equal [false, 'before'], driver.results[:alone]
    end
  end

  def test_nor_do_units_that_are_confirmed
    attempts = 0
    unit = -> { (attempts += 1) == 1 ? :failed : globals }
    driver = run_pool(FastRspec::Runner::ThreadPool.new(2), overlapping(unlucky: unit))

    assert_equal [false, 'before'], driver.results[:unlucky]
  end

  private

  def state = [ENV.to_h, Dir.pwd, $VERBOSE, $stdout, $stderr]
  def globals = [$VERBOSE, ENV.fetch('SURROUNDINGS', nil)]

  def overlapping(others)
    changed, saved, cleaned_up = Array.new(3) { Thread::Queue.new }
    units = {
      first: -> { changing_globals { (changed << true) && saved.pop } && (cleaned_up << true) && :done },
      second: -> { changed.pop && changing_globals { (saved << true) && cleaned_up.pop } },
      **others
    }
    Driver.new(units.keys) { |unit| units[unit].call }
  end

  def changing_globals
    before = globals
    $VERBOSE = nil
    ENV['SURROUNDINGS'] = 'changed'
    yield
  ensure
    $VERBOSE, ENV['SURROUNDINGS'] = before
  end
end
