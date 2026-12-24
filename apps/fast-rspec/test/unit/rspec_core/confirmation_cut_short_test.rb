# frozen_string_literal: true

require 'test_helper'
require_relative 'support/command'
require_relative 'support/pools'

# A second run that ends before it has come to everything that failed in the first.
class RSpecCoreConfirmationCutShortTest < Minitest::Test
  include RSpecCore::Command
  include RSpecCore::Pools

  # `once` finds what it has left behind, and with that ends the second run before `real`.
  def test_a_failure_that_the_second_run_does_not_come_to_still_counts
    skip 'on threads an example does not end its unit' unless POOLS.include?('fork')

    spec = <<~RUBY
      def first?(name); Dir.mkdir(name) && true; rescue Errno::EEXIST; false; end
      RSpec.configure { |c| c.after { |e| RSpec.world.wants_to_quit = true if e.exception && e.description == 'once' } }
      RSpec.describe('g') do
        it('clash') { raise 'x' if first?(ENV['CLASH'] || Dir.pwd) }
        it('once') { Dir.mkdir('left') }
        it('real') { raise 'y' }
      end
      3.times { |i| RSpec.describe("h\#{i}") { it('a') { sleep 0.1 } } }
    RUBY
    { '--fail-fast' => [nil, '..F'], '--no-fail-fast' => ['1', '..F...'] }.each do |option, (clash, dots)|
      result = run_spec(spec, option, env: workers('fork').merge('CLASH' => clash), clashes: true)

      came_back = !result.out.match?(/ of the first failure had run\..*\nReproduce: /)

      assert_equal [1, dots, false], [result.status, result.out[/^[.F]+$/], came_back], result.out
      assert_match(/^rspec \S+ # g real$/, result.out)
      assert_equal clash ? ['g clash: RuntimeError: x'] : [], result.out.scan(/^  \S+\[1\]: (.+)/).flatten
    end
  end
end
