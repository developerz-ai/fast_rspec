# frozen_string_literal: true

require_relative '../runner/support/pools'
require 'fast_rspec/isolation'

class GeneratorsIsolationTest < Minitest::Test
  include PoolFixtures

  Generators = FastRspec::Isolation::Generators

  # A second worker inside would fail to create the directory of the first.
  def test_a_worker_keeps_the_directory_until_its_unit_ends
    skip unless FORK

    Dir.mktmpdir do |dir|
      driver = releasing_after_units do
        fork_run((1..6).to_a) do |n|
          Generators.boot(n)
          2.times { Generators.occupy(File.join(dir, 'tmp')) }
          Dir.mkdir(File.join(dir, 'inside'))
          sleep 0.02
          Dir.rmdir(File.join(dir, 'inside'))
        end
      end

      assert_equal [6, {}], [driver.results.size, driver.crashes]
    end
  end

  private

  def releasing_after_units
    FastRspec::Runner::Hooks.on(:unit_end, :test) { Generators.release }
    yield
  ensure
    FastRspec::Runner::Hooks.off(:unit_end, :test)
  end
end
