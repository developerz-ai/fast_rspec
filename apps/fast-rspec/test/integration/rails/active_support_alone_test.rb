# frozen_string_literal: true

require_relative 'helper'

# A gem that has Active Support, but not Rails: `parallelize` runs its tests in processes of Active Support's own.
class ActiveSupportAloneTest < Minitest::Test
  include RailsAppHelper

  SUITE = <<~RUBY
    require 'fast_rspec'
    require 'active_support'
    require 'active_support/test_case'
    require 'active_support/testing/autorun'
    ActiveSupport::TestCase.parallelize(workers: Integer(ENV.fetch('ASKED')), threshold: Integer(ENV.fetch('THRESHOLD')))
    class ProcessTest < ActiveSupport::TestCase
      8.times { |i| test("t\#{i}") { File.write("pid\#{Process.pid}", ''); sleep 0.1 } }
    end
  RUBY

  def test_the_number_of_workers_told_goes_before_the_suites
    assert_equal 3, processes(3, nil)
    assert_equal 1, processes(3, 1)
    assert_equal 2, processes(3, 2)
  end

  def test_a_suite_that_asks_for_a_serial_run_gets_one
    assert_equal 1, processes(1, 2)
  end

  # 8 tests are too few for that of the suite.
  def test_who_names_a_number_does_without_the_threshold
    assert_equal 1, processes(3, nil, threshold: 50)
    assert_equal 2, processes(3, 2, threshold: 50)
  end

  private

  # How many processes ran tests.
  def processes(asked, told, threshold: 1)
    env = { 'ASKED' => asked.to_s, 'THRESHOLD' => threshold.to_s, 'FAST_RSPEC_WORKERS' => told&.to_s }
    in_app('suite.rb' => SUITE) do
      outcome = run_command('ruby', 'suite.rb', env: env)

      assert_passes outcome
      refute_output outcome, /Rails::|Railtie/
      Dir.glob(File.join(@app, 'pid*')).size
    end
  end
end
