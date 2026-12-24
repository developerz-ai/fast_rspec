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

  # Rails gives each test to whoever is free, so a class that takes long must not hold up the run.
  def test_the_tests_of_one_class_are_spread_over_the_workers
    tests = <<~RUBY
      require 'test_helper'

      class SlowTest < ActiveSupport::TestCase
        6.times { |index| test("sleeps \#{index}") { self.class.note("pid \#{Process.pid}") and sleep 0.2 } }
      end
    RUBY
    in_app('test/slow_test.rb' => tests) do
      write('test/test_helper.rb', read('test/test_helper.rb') + HOOKS)
      outcome = rails('test')

      assert_output(outcome, /6 runs, 0 assertions, 0 failures, 0 errors, 0 skips/)
      assert_operator(log.grep(/\Apid/).uniq.size, :>, 1) # the third may be ready too late
      assert_output(rails('test', '-n', 'sleeps 3'), /1 runs, 0 assertions/)
    end
  end

  # Each empties the directory they all write to before it starts.
  def test_generator_tests_take_turns_with_their_directory
    files = %w[Alpha Beta Gamma].to_h do |name|
      ["test/generators/#{name.downcase}_test.rb", <<~RUBY]
        require 'test_helper'
        require 'rails/generators/test_case'
        require 'rails/generators/rails/helper/helper_generator'

        class #{name}Test < Rails::Generators::TestCase
          tests Rails::Generators::HelperGenerator
          destination File.expand_path('../../tmp/generated', __dir__)
          setup :prepare_destination

          3.times do |index|
            test "writes \#{index}" do
              run_generator ['#{name}']
              sleep 0.1
              assert_equal ['#{name.downcase}_helper.rb'], Dir.children(File.join(destination_root, 'app/helpers'))
            end
          end
        end
      RUBY
    end

    in_app(files) { assert_passes(rails('test', env: { 'FAST_RSPEC_WORKERS' => '3' })) }
  end

  def test_a_run_below_the_threshold_stays_in_one_process
    in_parallel_app do
      outcome = rails('test', 'test/models/alpha_test.rb')

      assert_passes(outcome)
      assert_output(outcome, /Running 2 tests in a single process/)
      assert_equal(['database storage/test.sqlite3'], log.uniq)
    end
  end

  # As with PARALLEL_WORKERS.
  def test_a_number_that_fast_rspec_was_told_holds_below_the_threshold_too
    in_parallel_app do
      files = %w[test/models/alpha_test.rb test/models/beta_test.rb]
      outcome = rails('test', *files, env: { 'FAST_RSPEC_WORKERS' => '2' })

      assert_passes(outcome)
      assert_output(outcome, /Running 4 tests in parallel using 2 processes/)
      assert_equal(['setup 0', 'setup 1'], log.grep(/\Asetup/).sort)

      assert_output(rails('test', *files, env: { 'FAST_RSPEC_WORKERS' => '1' }), /4 runs, 4 assertions, 0 failures/)
      assert_equal(2, log.grep(/\Asetup/).size)
    end
  end

  # On Rails such a suite runs in one process, against the test database.
  def test_a_suite_that_never_asks_for_workers_has_them_too
    in_parallel_app(hooks: HOOKS.sub(/^ *parallelize\(.*\n/, '')) do
      outcome = rails('test', env: { 'FAST_RSPEC_WORKERS' => '3' })

      assert_passes(outcome)
      assert_output(outcome, /6 runs, 6 assertions, 0 failures, 0 errors, 0 skips/)
      # One that has come too far in the order for what is left makes way for a new one, which is set up as well.
      assert_equal(['setup 0', 'setup 1', 'setup 2'], log.grep(/\Asetup/).uniq.sort)
      assert_equal(3, log.grep(/\Adatabase/).uniq.size)
    end
  end

  def test_parallel_workers_wins_over_the_number_in_the_code
    in_parallel_app do
      assert_passes(rails('test', env: { 'PARALLEL_WORKERS' => '2' }))
      assert_equal(['setup 0', 'setup 1'], log.grep(/\Asetup/).sort)
    end
  end

  # The hint after a failure says to try that. Rows in the test database, which fixtures leave there,
  # make a run have workers however short it is, but not against the user's word.
  def test_the_number_of_workers_fast_rspec_was_told_wins_over_rows_and_the_code
    in_parallel_app do
      write('test/test_helper.rb', "#{read('test/test_helper.rb')}\nPost.create!(title: 'left')\n")
      write('test/pid_test.rb', "require 'test_helper'\nclass PidTest < ActiveSupport::TestCase\n  " \
                                "6.times { |i| test(i.to_s) { self.class.note(\"pid \#{Process.ppid}\") } }\nend\n")
      serial, two = %w[1 2].map { |count| rails('test', 'test/pid_test.rb', env: { 'FAST_RSPEC_WORKERS' => count }) }

      [serial, two].each { |outcome| assert_passes(outcome) }
      refute_output(serial, /in parallel/)
      assert_output(two, /in parallel using 2 processes/)
      assert_equal(['setup 0', 'setup 1'], log.grep(/\Asetup/).sort)
    end
  end

  # parallel_tests numbers its processes; workers would take the databases of the others.
  def test_one_of_several_processes_starts_no_workers
    in_parallel_app do
      outcome = rails('test', env: { 'PARALLEL_TEST_GROUPS' => '2', 'TEST_ENV_NUMBER' => '2' })

      assert_passes(outcome)
      assert_output(outcome, /6 runs, 6 assertions, 0 failures/)
      refute_output(outcome, /in parallel/)
      assert_equal(1, log.uniq.size, log)
    end
  end

  # `rails test` beside `rails test:system`, say, each with databases of its own. Rails adds the
  # worker's number to whatever name the file gives, before 8.1 with a dash.
  def test_a_suffix_of_the_projects_own_stays_in_the_names_of_the_databases
    in_parallel_app do
      yaml = read('config/database.yml')
      write('config/database.yml', yaml.sub('test.sqlite3', "test<%= ENV['TEST_ENV_NUMBER'] %>.sqlite3"))
      outcome = rails('test', env: { 'PARALLEL_WORKERS' => '2', 'TEST_ENV_NUMBER' => '_sys' })

      assert_passes(outcome)
      assert_equal(['database storage/test_sys.sqlite3_0', 'database storage/test_sys.sqlite3_1'],
                   log.grep(/\Adatabase/).uniq.sort.map { |line| line.sub(/-(\d)\z/, '_\1') })
    end
  end

  def test_a_failed_setup_fails_the_tests_of_its_worker
    hooks = "ActiveSupport::TestCase.parallelize_setup { |worker| raise 'no disk left' if worker == 1 }\n"
    in_parallel_app(hooks: HOOKS + hooks) do
      outcome = rails('test', env: { 'FAST_RSPEC_CONFIRM' => '0' })

      refute_predicate(outcome, :success?)
      assert_output(outcome, /no disk left/)
      assert_output(outcome, /6 runs, .*, 0 failures, [1-9] errors/)
      # The tests pass in another worker, and the run says what was wrong with this one.
      assert_passes(confirmed = rails('test'))
      assert_output(confirmed, /passed alone.*no disk left/m)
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
