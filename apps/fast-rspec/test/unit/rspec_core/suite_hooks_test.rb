# frozen_string_literal: true

require 'test_helper'
require 'timeout'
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

  # It is made before the fork, once, and every worker has the hook that deletes it.
  def test_a_directory_made_by_a_helper_is_there_until_the_last_example
    helper = <<~RUBY
      require 'fileutils'
      Dir.mkdir('shared')
      RSpec.configure { |c| c.after(:suite) { FileUtils.remove_entry('shared') if File.directory?('shared') } }
    RUBY
    slow = "RSpec.describe('slow') { 6.times { |i| it(i) { sleep 0.1; expect(Dir.exist?('shared')).to be true } } }"
    quick = Array.new(4) { |i| "RSpec.describe('quick#{i}') { it('a') {} }" }.join("\n")
    POOLS.each do |pool|
      with_specs('a_spec.rb' => "#{helper}#{slow}", 'b_spec.rb' => quick) do |dir|
        result = rspec(dir, 'a_spec.rb', 'b_spec.rb', env: workers(pool))

        assert_includes result.out, "10 examples, 0 failures\n", pool
        refute_path_exists File.join(dir, 'shared'), pool
      end
    end
  end

  # By the runtime log the long one goes ahead, and then its worker has come too far for the others.
  def test_nobody_is_replaced_by_way_of_the_hooks_while_others_run
    spec = <<~RUBY
      require 'fileutils'
      Dir.mkdir('shared')
      RSpec.configure { |c| c.after(:suite) { FileUtils.rm_rf('shared') } }
      9.times { |i| RSpec.describe("g\#{i}") { it('a') { sleep 0.2; expect(Dir.exist?('shared')).to be true } } }
      RSpec.describe('long') { it('a') { sleep 0.8; expect(Dir.exist?('shared')).to be true } }
    RUBY
    with_specs('a_spec.rb' => spec) do |dir|
      3.times do
        result = rspec(dir, 'a_spec.rb', env: { 'FAST_RSPEC_WORKERS' => '2' })

        assert_includes result.out, "10 examples, 0 failures\n"
      end
    end
  end

  # The other worker waits for the lock when this one has run everything.
  def test_a_worker_that_still_starts_does_not_keep_the_hooks_of_another_waiting
    spec = <<~RUBY
      RSpec.configure do |c|
        c.before(:suite) { ($lock = File.open('lock', 'w')).flock(File::LOCK_EX) }
        c.after(:suite) { $lock.flock(File::LOCK_UN) }
      end
      6.times { |i| RSpec.describe("g\#{i}") { it('a') { sleep 0.05 } } }
      RSpec.describe('long') { it('a') { sleep 0.3 } }
    RUBY
    with_specs('a_spec.rb' => spec) do |dir|
      2.times do # the second time the long one goes ahead, and others are left when its worker rests
        result = Timeout.timeout(30) { rspec(dir, 'a_spec.rb', env: { 'FAST_RSPEC_WORKERS' => '2' }) }

        assert_includes result.out, "7 examples, 0 failures\n"
      end
    end
  end

  # Each leaves its part, and the first puts them together.
  def test_hooks_may_wait_for_those_of_the_other_workers
    spec = <<~RUBY
      RSpec.configure do |c|
        c.before(:suite) { File.write("started\#{ENV['TEST_ENV_NUMBER']}", '') }
        c.after(:suite) do
          File.write("part\#{ENV['TEST_ENV_NUMBER']}", '')
          sleep 0.02 until ENV['TEST_ENV_NUMBER'] == '2' || Dir['part*'].size == Dir['started*'].size
        end
      end
      4.times { |i| RSpec.describe("g\#{i}") { it('a') { sleep 0.2 } } }
    RUBY
    result = Timeout.timeout(30) { run_spec(spec, env: { 'FAST_RSPEC_WORKERS' => '2' }) }

    assert_includes result.out, "4 examples, 0 failures\n"
  end

  # By the runtime log the first worker takes the long one, and has then come too far for the others.
  def test_a_worker_that_rests_goes_on_in_a_new_process_where_the_other_could_not_be_set_up
    spec = <<~RUBY
      RSpec.configure do |c|
        c.before(:suite) { sleep(0.8) && raise('port in use') if ENV['TEST_ENV_NUMBER'] == '2' && File.exist?('again') }
        c.after(:suite) {}
      end
      8.times { |i| RSpec.describe("g\#{i}") { it('a') { sleep 0.05 } } }
      RSpec.describe('long') { it('a') { sleep 0.4 } }
    RUBY
    with_specs('a_spec.rb' => spec) do |dir|
      2.times do
        result = rspec(dir, 'a_spec.rb', env: { 'FAST_RSPEC_WORKERS' => '2' })

        assert_includes result.out, "9 examples, 0 failures\n", result.err
        File.write(File.join(dir, 'again'), '')
      end
    end
  end

  # Or most Rails apps would wait for nothing.
  def test_our_own_hook_for_webmock_is_nothing_to_wait_for
    waits = ->(config) { "#{config}puts RSpec.configuration.after_suite_hooks?" }
    own, project = ["require 'webmock/rspec'\n", "RSpec.configure { |c| c.after(:suite) {} }\n"].map do |config|
      run_spec(waits.call(config)).out.lines.first
    end

    assert_equal %W[false\n true\n], [own, project]
  end

  # As many as parallel_tests has made: a suite has a database, a port or the like for each.
  def test_replaced_and_exclusive_workers_get_no_number_beyond_the_workers
    spec = <<~RUBY
      RSpec.configure do |c|
        c.before(:suite) { File.write('numbers', "\#{ENV['TEST_ENV_NUMBER'].inspect}\n", mode: 'a') }
        c.after(:suite) {}
      end
      20.times { |i| RSpec.describe("g\#{i}") { it('a') { sleep(i % 5 == 4 ? 0.4 : 0.02) } } }
      2.times { |i| RSpec.describe("alone\#{i}", exclusive: true) { it('a') {} } }
    RUBY
    with_specs('a_spec.rb' => spec) do |dir|
      2.times do
        result = rspec(dir, 'a_spec.rb', env: workers('fork').merge('FAST_RSPEC_WORKERS' => '2'))

        assert_includes result.out, '22 examples, 0 failures'
      end
      numbers = File.readlines(File.join(dir, 'numbers'), chomp: true)

      assert_operator numbers.size, :>, 4
      assert_equal ['""', '"2"'], numbers.uniq.sort
    end
  end
end
