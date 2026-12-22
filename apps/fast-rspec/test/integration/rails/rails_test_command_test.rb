# frozen_string_literal: true

require_relative 'helper'

# `rails test` with Rails' own way to ask for workers, `parallelize`.
# rubocop:disable-next Minitest/MultipleAssertions -- booting an app is slow, so each test looks at a run from all sides
class RailsTestCommandTest < Minitest::Test
  include RailsAppHelper

  HOOKS = <<~RUBY
    class ActiveSupport::TestCase
      def self.note(line) = File.write('hooks.log', "\#{line}\\n", mode: 'a')

      parallelize(workers: 3, threshold: 5)
      parallelize_before_fork { note('before_fork') } if respond_to?(:parallelize_before_fork)
      parallelize_setup { |worker| note("setup \#{worker}") }
      parallelize_teardown { |worker| note("teardown \#{worker.inspect}") }
    end
  RUBY

  # Each test would see the others' posts if workers shared a database or did not roll back.
  def database_test(name)
    <<~RUBY
      require 'test_helper'

      class #{name} < ActiveSupport::TestCase
        2.times do |index|
          test "writes \#{index}" do
            self.class.note("database \#{Post.connection_db_config.database}")
            Post.create!(title: '#{name}')
            sleep 0.2
            assert_equal ['#{name}'], Post.pluck(:title)
          end
        end
      end
    RUBY
  end

  def in_parallel_app(hooks: HOOKS)
    files = %w[Alpha Beta Gamma].to_h { |name| ["test/models/#{name.downcase}_test.rb", database_test("#{name}Test")] }
    in_app(files) do
      write('test/test_helper.rb', read('test/test_helper.rb') + hooks)
      yield
    end
  end

  def log = read('hooks.log').lines(chomp: true)

  def test_parallelize_runs_the_hooks_in_every_worker
    in_parallel_app do
      outcome = rails('test')

      assert_passes(outcome)
      assert_output(outcome, /Running 6 tests in parallel using 3 processes/)
      assert_output(outcome, /6 runs, 6 assertions, 0 failures, 0 errors, 0 skips/)
      assert_equal(['setup 0', 'setup 1', 'setup 2'], log.grep(/\Asetup/).sort)
      final = rails_version >= Gem::Version.new('8.1') ? ['teardown nil'] : []

      assert_equal(['teardown 0', 'teardown 1', 'teardown 2', *final], log.grep(/\Ateardown/).sort)
      assert_equal(final.empty? ? 0 : 1, log.count('before_fork'))
      assert_equal(3, log.grep(/\Adatabase/).uniq.size)
    end
  end

  def test_a_run_below_the_threshold_stays_in_one_process
    in_parallel_app do
      outcome = rails('test', 'test/models/alpha_test.rb')

      assert_passes(outcome)
      assert_output(outcome, /Running 2 tests in a single process/)
      assert_equal(['database storage/test.sqlite3'], log.uniq)
    end
  end

  def test_parallel_workers_wins_over_the_number_in_the_code
    in_parallel_app do
      assert_passes(rails('test', env: { 'PARALLEL_WORKERS' => '2' }))
      assert_equal(['setup 0', 'setup 1'], log.grep(/\Asetup/).sort)
    end
  end

  def test_a_failed_setup_fails_the_tests_of_its_worker
    hooks = "ActiveSupport::TestCase.parallelize_setup { |worker| raise 'no disk left' if worker == 1 }\n"
    in_parallel_app(hooks: HOOKS + hooks) do
      outcome = rails('test')

      refute_predicate(outcome, :success?)
      assert_output(outcome, /no disk left/)
      assert_output(outcome, /6 runs, .*, 0 failures, [1-9] errors/)
    end
  end

  # Threads share one database, so these tests only read.
  THREADED = <<~RUBY
    require 'test_helper'

    class ThreadedTest < ActiveSupport::TestCase
      2.times do |index|
        test "loads models \#{index}" do
          assert_predicate Post.new(title: 'A'), :valid?
        end
      end
    end
  RUBY

  def test_threads
    in_parallel_app(hooks: HOOKS.sub('threshold: 5', 'threshold: 0, with: :threads')) do
      write('test/models/threaded_test.rb', THREADED)
      outcome = rails('test', 'test/models/threaded_test.rb')

      assert_passes(outcome)
      assert_output(outcome, /using 3 threads/)
      assert_output(outcome, /2 runs, \d+ assertions, 0 failures, 0 errors/)
    end
  end

  def test_a_failure_says_how_to_run_it_again
    failing = <<~RUBY
      require 'test_helper'

      class DraftTest < ActiveSupport::TestCase
        test 'passes' do
          assert true
        end

        test 'fails' do
          assert_equal 1, 2
        end
      end
    RUBY
    in_app('test/draft_test.rb' => failing) do
      outcome = rails('test')

      refute_predicate(outcome, :success?)
      assert_output(outcome, %r{^bin/rails test test/draft_test\.rb:8$})
      assert_output(outcome, /2 runs, 2 assertions, 1 failures/)
      assert_output(rails('test', 'test/draft_test.rb:5'), /1 runs, 1 assertions, 0 failures/)
      assert_output(rails('test', '-n', 'test_fails'), /1 runs, 1 assertions, 1 failures/)
      assert_output(rails('test', '--fail-fast', '-v'), /DraftTest#test_fails/)
    end
  end

  def test_no_upstream_minitest_is_loaded
    script = <<~RUBY
      require 'test_helper'

      class FeaturesTest < ActiveSupport::TestCase
        test 'ours' do
          assert_empty $LOADED_FEATURES.grep(%r{/gems/minitest-[^/]+/lib})
        end
      end
    RUBY
    in_app('test/features_test.rb' => script) { assert_passes(rails('test')) }
  end
end
