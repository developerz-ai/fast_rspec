# frozen_string_literal: true

require 'test_helper'
require_relative 'support/command'
require_relative 'support/pools'

# A `before(:suite)` that works once for each TEST_ENV_NUMBER, on a database that it cannot empty, say. With
# upstream there is one process for each. We start more: for what failed, for what runs alone, for what is left.
class RSpecCoreSuiteHooksTest < Minitest::Test
  include RSpecCore::Command
  include RSpecCore::Pools

  ONCE = <<~RUBY
    RSpec.configure do |c|
      c.before(:suite) do
        File.open("slot\#{ENV['TEST_ENV_NUMBER']}", File::WRONLY | File::CREAT | File::EXCL).close
      rescue Errno::EEXIST
        raise 'is not empty'
      end
    end
  RUBY

  def setup
    skip unless Process.respond_to?(:fork)
  end

  # In the second run, what failed goes first, and then its worker has come too far for the others.
  def test_nothing_is_lost_where_the_hook_fails_in_a_later_worker
    spec = "#{ONCE}8.times { |i| RSpec.describe(i.to_s) { 3.times { |n| it(n.to_s) { sleep 0.05 } } } }\n" \
           "RSpec.describe('last') { it('a') { expect(1).to eq 2 } }"
    with_specs('a_spec.rb' => spec) do |dir|
      2.times do
        Dir[File.join(dir, 'slot*')].each { |slot| File.delete(slot) }
        result = rspec(dir, 'a_spec.rb', env: { 'FAST_RSPEC_WORKERS' => '2' }, clashes: true)

        assert_match(/^25 examples, 1 failure/, result.out)
        assert_includes result.out, 'rspec ./a_spec.rb:9 # last a'
        assert_match(/failures count without a second run, as the suite could not be set up .* is not empty/,
                     result.err)
      end
    end
  end

  # A serial run would have run the hook once, and passed.
  def test_the_others_run_what_a_worker_would_have_run_in_which_the_hook_fails
    spec = <<~RUBY
      RSpec.configure do |c|
        c.before(:suite) do
          File.open('first', File::WRONLY | File::CREAT | File::EXCL).close
          File.write("up\#{Process.pid}", '')
        rescue Errno::EEXIST
          sleep 0.5
          raise 'early'
        end
      end
      RSpec.configure { |c| c.after(:suite) { raise 'nothing to stop' unless File.exist?("up\#{Process.pid}") } }
      12.times { |i| RSpec.describe("g\#{i}") { it('a') { sleep 0.1 } } }
    RUBY
    result = run_spec(spec, env: workers('fork'), clashes: true)

    assert_equal [0, '12 examples, 0 failures'], [result.status, result.out[/^12 examples.*/]], result.out
    assert_equal 2, result.err.scan(/workers? [\d, ]+ runs? no tests/).join.scan(/\d/).size, result.err
    assert_match(/ no tests, as the suite could not be set up there, .* early/, result.err)
  end

  # Not once for each worker, nor for those that run alone afterwards.
  def test_a_hook_that_fails_everywhere_is_reported_once
    spec = "RSpec.configure { |c| c.before(:suite) { File.write('ran', '.', mode: 'a') && raise('no server') } }\n" \
           "#{groups('it(%q(a)) {}')}\nRSpec.describe('alone', exclusive: true) { it('a') {} }"
    with_specs('a_spec.rb' => spec) do |dir|
      result = rspec(dir, 'a_spec.rb', env: workers('fork'))

      assert_equal [1, ''], [result.status, result.err]
      assert_equal ['An error occurred in a', '0 examples, 0 failures, 1 error occurred outside of examples'],
                   result.out.scan(/An error occurred in a|^\d+ examples.*/)
      assert_operator File.size(File.join(dir, 'ran')), :<=, 3
    end
  end

  # Whatever has not run must not look as if it had.
  def test_what_only_a_new_worker_could_run_is_mentioned
    alone = "2.times { |i| RSpec.describe(i.to_s, exclusive: true) { it('a') {} } }"
    spec = "#{ONCE}#{groups('it(%q(a)) {}')}\n#{alone}"
    result = run_spec(spec, env: workers('fork'))

    assert_equal 1, result.status
    assert_includes result.out, '4 examples, 0 failures, 1 error occurred outside of examples'
    assert_match(/2 classes or groups have not run, as the suite could not be set up .* is not empty/, result.out)
  end
end
