# frozen_string_literal: true

require 'test_helper'
require_relative 'support/command'
require_relative 'support/pools'

# Where the report has what ran again, and what belongs to it.
class RSpecCoreConfirmationOrderTest < Minitest::Test
  include RSpecCore::Command
  include RSpecCore::Pools

  # True only for the first process or thread that asks for this name.
  FIRST = "def first?(name); Dir.mkdir(name.to_s) && true; rescue Errno::EEXIST; false; end\n"

  # The report goes on without those that run again. A serial run has none.
  IMPATIENT = <<~RUBY
    if ENV['FAST_RSPEC_POOL']
      require 'fast_rspec/rspec/core/parallel/replay'
      RSpec::Core::Parallel::Replay.send(:remove_const, :PATIENCE)
      RSpec::Core::Parallel::Replay::PATIENCE = -1
    end
  RUBY

  def test_what_is_told_at_the_end_is_in_the_order_of_a_serial_run
    spec = <<~RUBY
      #{IMPATIENT}
      #{FIRST}
      9.times do |i|
        RSpec.describe("g\#{i}", exclusive: i == 6) do
          it('a') { sleep 0.05; i == 4 ? skip('later') : (raise "x\#{i}" if i % 3 == 0) }
          it('b') { raise 'once' if i == 4 && ENV['FAST_RSPEC_POOL'] && first?(i) }
        end
      end
    RUBY
    ending = ->(result) { result.normalized[/^Pending:.*?(?=^Failed with|\z)/m] }
    serial = run_spec(spec, '-fp')
    json = run_spec(spec, '-fj').normalized

    POOLS.each do |pool|
      env = workers(pool)
      parallel = run_spec(spec, '-fp', env: env, clashes: true)

      refute_equal serial.out[/^[.F*]+$/], parallel.out[/^[.F*]+$/]
      assert_equal ending.call(serial), ending.call(parallel)
      assert_equal json, run_spec(spec, '-fj', env: env, clashes: true).normalized
    end
  end

  # The parts of a divided group that failed come last, in the group once more, under their numbers.
  def test_failures_reported_late_are_numbered_as_in_the_list
    spec = <<~RUBY
      #{IMPATIENT}
      RSpec.describe('outer') do
        6.times { |i| describe("n\#{i}") { it('a') { sleep 0.05; raise 'x' if i == 1 || i == 3 } } }
      end
    RUBY
    each_pool(spec, '-fd', clashes: true) do |result|
      assert_includes result.out, <<~TEXT
          n5
            a
          n1
            a (FAILED - 1)
          n3
            a (FAILED - 2)

        Failures:

          1) outer n1 a
      TEXT
    end
  end

  # The first answer of all is a failure that does not count yet, in a group that others have parts of, too.
  def test_what_before_suite_says_comes_before_all_groups
    spec = <<~RUBY
      #{FIRST}
      RSpec.configure { |config| config.before(:suite) { config.reporter.message('set up') } }
      RSpec.describe('outer') do
        6.times { |i| describe("n\#{i}") { it('a') { i.zero? ? sleep(1) : (raise 'x' if first?(i)) } } }
      end
    RUBY
    each_pool(spec, '-fd', clashes: true) { |result| assert_match(/\A\s*set up\s+outer$/, result.out) }
  end
end
