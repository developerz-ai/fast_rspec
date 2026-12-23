# frozen_string_literal: true

require_relative 'support/pools'

# One thread requires a file and is about to define a constant; the other autoloads that constant
# and waits for the file. On JRuby neither ever gets any further.
class DeadlocksTest < Minitest::Test
  include PoolFixtures

  module Lazy
    LOADING = Thread::Queue.new
  end

  def setup
    skip 'only JRuby can tell that threads are in a deadlock' unless FastRspec::Runner::Deadlocks.expected?
    Lazy::LOADING.clear
  end

  def test_a_unit_in_a_deadlock_fails_and_runs_again_alone
    overlapping(:InUnits) do |definer, autoloader|
      driver = Driver.new(%i[definer autoloader]) { |unit| (unit == :definer ? definer : autoloader).call }
      Timeout.timeout(60) { run_pool(FastRspec::Runner::ThreadPool.new(2), driver) }

      assert_equal [{ definer: :defined, autoloader: :found }, {}], [driver.results, driver.crashes]
      assert_equal [[:autoloader, false]], driver.failures
    end
  end

  def test_it_says_what_has_happened
    overlapping(:Unconfirmed) do |definer, autoloader|
      driver = Driver.new(%i[definer autoloader]) { |unit| (unit == :definer ? definer : autoloader).call }
      Timeout.timeout(60) { run_pool(FastRspec::Runner::ThreadPool.new(2), driver, confirm: false) }

      assert_equal({ definer: :defined }, driver.results)
      assert_includes driver.crashes[:autoloader], 'ThreadError: deadlock: this thread and another one'
    end
  end

  # Workers boot one at a time, in any order. It is the second that waits, for the first has to run the definer.
  def test_a_worker_that_deadlocks_while_it_boots_has_not_booted
    overlapping(:InBoot) do |definer, autoloader|
      driver = Driver.new(%i[definer other]) { |unit| unit == :definer ? definer.call : unit }
      driver.define_singleton_method(:boot) { |id| threads.empty? ? super(id) : autoloader.call }
      error = Timeout.timeout(60) do
        assert_raised(FastRspec::Runner::BootError) { run_pool(FastRspec::Runner::ThreadPool.new(2), driver) }
      end

      assert_match(/\Aworker [01] failed to start: ThreadError: deadlock/, error.message)
    end
  end

  private

  # Yields what the two threads have to do, for a constant of this name.
  def overlapping(name)
    Dir.mktmpdir do |dir|
      file = File.join(dir, 'lazy.rb')
      File.write(file, <<~RUBY)
        module #{Lazy}
          LOADING << true
          sleep 0.5
          module #{name}; end
        end
      RUBY
      Lazy.autoload(name, file)
      autoloader = lambda do
        sleep 0.01 while Lazy::LOADING.empty?
        Lazy.const_get(name) && :found
      end
      definer = lambda do
        require file
        :defined
      end
      yield definer, autoloader
    end
  end
end
