# frozen_string_literal: true

require 'test_helper'

class ConfigurationTest < Bootstrap::Test
  KEYS = %w[FAST_RSPEC_WORKERS FAST_RSPEC_POOL FAST_RSPEC_DISABLE].freeze

  def test_defaults_to_every_core_without_forcing_workers
    config = configuration

    assert_equal Etc.nprocessors, config.workers
    refute_predicate config, :workers_forced?
  end

  def test_an_explicit_worker_count_is_forced_from_either_side
    assert_predicate configuration('FAST_RSPEC_WORKERS' => '3'), :workers_forced?
    assert_predicate configuration.tap { |c| c.workers = 2 }, :workers_forced?
  end

  def test_batteries_can_be_disabled_from_the_environment
    config = configuration('FAST_RSPEC_DISABLE' => 'vcr, capybara')

    assert_equal([true, true, false], %i[vcr capybara faker].map { |name| config.disabled?(name) })
  end

  private

  def configuration(env = {})
    saved = KEYS.to_h { |key| [key, ENV.delete(key)] }
    ENV.update(env)
    FastRspec::Configuration.new
  ensure
    ENV.update(saved)
  end
end
