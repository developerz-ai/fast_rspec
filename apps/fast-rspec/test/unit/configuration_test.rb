# frozen_string_literal: true

require 'test_helper'

class ConfigurationTest < Minitest::Test
  KEYS = %w[FAST_RSPEC_WORKERS FAST_RSPEC_POOL FAST_RSPEC_DISABLE FAST_RSPEC_CONFIRM PARALLEL_TEST_GROUPS
            TEST_ENV_NUMBER].freeze

  # Those that a container may use, if that is where this runs.
  PROCESSORS = FastRspec::Runner::Machine.new.processors

  def test_defaults_to_every_core_without_forcing_workers
    config = configuration

    assert_equal PROCESSORS, config.workers
    refute_predicate config, :workers_forced?
  end

  def test_an_explicit_worker_count_is_forced_from_either_side
    assert_predicate configuration('FAST_RSPEC_WORKERS' => '3'), :workers_forced?
    assert_predicate configuration.tap { |c| c.workers = 2 }, :workers_forced?
  end

  # parallel_tests gives the first of its processes an empty number.
  def test_one_of_several_processes_starts_no_workers
    assert_equal 1, configuration('TEST_ENV_NUMBER' => '').workers
    assert_equal 1, configuration('PARALLEL_TEST_GROUPS' => '4').workers
    refute_predicate configuration('TEST_ENV_NUMBER' => '2'), :workers_forced?
  end

  # Tools only count. Anything else is how a project tells runs apart that go on at the same time.
  def test_a_suffix_of_the_projects_own_does_not_mean_that_the_suite_is_divided
    config = configuration('TEST_ENV_NUMBER' => '_sys')

    assert_equal [PROCESSORS, false, '_sys'], [config.workers, config.divided?, config.env_suffix]
    assert_equal ['', ''], [configuration('TEST_ENV_NUMBER' => '2'), configuration].map(&:env_suffix)
  end

  def test_one_of_several_processes_starts_workers_when_told_to
    assert_equal 3, configuration('TEST_ENV_NUMBER' => '2', 'FAST_RSPEC_WORKERS' => '3').workers
  end

  def test_a_limit_is_no_request_and_does_not_override_one
    limited = configuration.tap { |c| c.limit_workers(3) }
    forced = configuration('FAST_RSPEC_WORKERS' => '5').tap { |c| c.limit_workers(3) }

    assert_equal([[3, false], [5, true]], [limited, forced].map { |c| [c.workers, c.workers_forced?] })
  end

  def test_batteries_can_be_disabled_from_the_environment
    config = configuration('FAST_RSPEC_DISABLE' => 'vcr, capybara')

    assert_equal([true, true, false], %i[vcr capybara faker].map { |name| config.disabled?(name) })
  end

  def test_failures_are_confirmed_unless_told_otherwise
    values = [{}, { 'FAST_RSPEC_CONFIRM' => '1' }, { 'FAST_RSPEC_CONFIRM' => '0' }]

    assert_equal([true, true, false], values.map { |env| configuration(env).confirm_failures })
  end

  def test_an_empty_variable_is_not_set
    config = configuration(KEYS.grep(/FAST_RSPEC/).to_h { |key| [key, ''] })

    assert_equal [PROCESSORS, false, true], [config.workers, config.workers_forced?, config.confirm_failures]
    assert_equal configuration.pool, config.pool
  end

  # In RSpec.configure or a helper, where it can be corrected, not in the environment.
  def test_only_the_environment_can_misname_the_pool
    config = configuration('FAST_RSPEC_POOL' => 'forks')

    assert_predicate config, :misnamed_pool?
    config.pool = :thread

    refute_predicate config, :misnamed_pool?
    refute_predicate configuration.tap { |c| c.pool = :forks }, :misnamed_pool?
  end

  private

  def configuration(env = {})
    saved = KEYS.to_h { |key| [key, ENV.delete(key)] }
    ENV.update(env)
    FastRspec::Configuration.new
  ensure
    KEYS.each { |key| ENV.delete(key) }
    ENV.update(saved)
  end
end
