# frozen_string_literal: true

require 'test_helper'
require_relative 'support/command'
require_relative 'support/pools'

# The line printed after a parallel run with a failure, pasted into a shell.
class RSpecCoreReproductionTest < Minitest::Test
  include RSpecCore::Command
  include RSpecCore::Pools

  # bash failing as zsh does on a glob that matches nothing, and zsh where there is one.
  SHELLS = [%w[bash -O failglob -c], (%w[zsh -c] if system('command -v zsh >/dev/null 2>&1'))].compact.freeze

  # Upstream's command for the example does for one that has failed alone, too.
  def test_only_where_other_tests_may_be_the_reason_and_for_people
    spec = groups('it(%q(a)) { raise %q(x) if i == 2 }')
    command = /Reproduce: .* rspec --order defined:\d+ \S*a_spec\.rb\\\[[\d,]*3\\\]/
    serial = run_spec(spec)

    each_pool(spec) { |result| assert_equal serial.normalized, result.normalized }
    POOLS.each do |pool|
      env = workers(pool).merge('FAST_RSPEC_CONFIRM' => '0')
      out = run_spec(spec, env: env).out

      assert_match(/^The command .* tests in other workers were involved\. .*\n#{command}\n\z/, out)
      refute_includes "#{serial.out}#{run_spec(spec, '-fj', env: env).out}", 'Reproduce'
    end
  end

  # Two groups with one file between them. In the command there is only one.
  def test_a_failure_that_needs_its_neighbours_says_so_when_repeated
    skip 'threads run stubs of $stdout and the like alone, and these at the same time' unless POOLS.include?('fork')

    spec = <<~RUBY
      2.times do |i|
        RSpec.describe("g\#{i}") do
          it('a') { File.open('shared', File::CREAT | File::EXCL).close; sleep 1; File.delete('shared') }
        end
      end
    RUBY
    with_specs('a_spec.rb' => spec) do |dir|
      first = rspec(dir, 'a_spec.rb', env: workers('fork').merge('FAST_RSPEC_CONFIRM' => '0'))
      again = rerun(dir, first.out[/^Reproduce: (.*)$/, 1])

      assert_includes first.out, '2 examples, 1 failure'
      assert_match(/^1 example, 0 failures\n\nPassed without the other workers: .* at the same time/, again.out)
    end
  end

  # A worker's second unit fails: each one is seeded, not only the first. Four on three workers
  # make sure that there is a second one.
  def test_repeats_the_random_values
    spec = "require 'faker'\n" + groups(<<~RUBY)
      it('a') do
        values = [Faker::Number.number(digits: 9), rand(10**9)]
        count = Thread.current.thread_variable_get(:count).to_i + 1
        Thread.current.thread_variable_set(:count, count)
        raise values.inspect if count == 2
      end
    RUBY
    POOLS.each do |pool|
      with_specs('a_spec.rb' => spec) do |dir|
        first = rspec(dir, 'a_spec.rb', env: workers(pool), clashes: true)
        again = rerun(dir, first.out[/^Reproduce: (.*)$/, 1])
        numbers = pool == 'fork' ? /RuntimeError:\s+\[(\d+, \d+)\]/ : /RuntimeError:\s+\[(\d+)/
        values = ->(result) { result.out[numbers, 1] }

        refute_nil values.call(first), first.out
        assert_equal values.call(first), values.call(again), again.out
      end
    end
  end

  # Alone, too, this fails, but a run by the name of the file would have other numbers.
  def test_a_failure_with_random_numbers_that_came_back_alone
    skip 'the numbers of threads are not their own' unless POOLS.include?('fork')

    with_specs('a_spec.rb' => groups('it(%q(a)) { raise rand(10**9).to_s if i == 2 }')) do |dir|
      first = rspec(dir, 'a_spec.rb', env: workers('fork'))
      again = rerun(dir, first.out[/^The first failure has used random numbers\. .*\nReproduce: (.*)$/, 1])

      assert_equal first.out[/RuntimeError:\s+(\d+)/, 1], again.out[/RuntimeError:\s+(\d+)/, 1], again.out
    end
  end

  # What the worker ran, not what the command line selected: here not `setup`, which would
  # make every `victim` pass. Four groups on three workers: at least one runs a second victim,
  # which fails and names its worker's history. The file name needs quoting, and `%7C` in it
  # must not come back as the separator of the sequence.
  def test_runs_what_the_worker_ran
    spec = groups(<<~RUBY)
      it('setup') { $setup = true }
      it('victim') do
        history = [*Thread.current.thread_variable_get(:history), i]
        Thread.current.thread_variable_set(:history, history)
        raise "after \#{history}" if history.size == 2 && !$setup
      end
    RUBY
    with_specs('cart prices%7C_spec.rb' => spec) do |dir|
      first = rspec(dir, 'cart prices%7C_spec.rb', '-e', 'victim', env: workers(POOLS.first), clashes: true)
      line = first.out[/^Reproduce: (.*)$/, 1]
      history = first.out[/after (\[\d, \d\])/, 1]

      refute_nil line && history, first.out
      SHELLS.each do |shell|
        again = rerun(dir, line, shell)

        assert_match(/^2 examples, 1 failure$/, again.out, "#{shell}: #{again.out}#{again.err}")
        assert_equal history, again.out[/after (\[\d, \d\])/, 1]
      end
    end
  end

  # Even if it is not the one of a serial run, to try out which unit gets in the way of which.
  def test_sequence_runs_its_units_in_its_own_order
    spec = <<~RUBY
      RSpec.describe('g') do
        it('a') { puts 'g a' }
        describe('n') { it('b') { puts 'n b' } }
      end
      RSpec.describe('h') { it('c') { puts 'h c' } }
    RUBY
    with_specs('a_spec.rb' => spec) do |dir|
      sequence = './a_spec.rb[2]|./a_spec.rb[1:2]|./a_spec.rb[1] own'
      result = rspec(dir, 'a_spec.rb', '-fd', env: workers('fork').merge('FAST_RSPEC_SEQUENCE' => sequence))

      assert_equal ['h c', 'n b', 'g a'], result.out.scan(/^\w \w$/), result.out
      assert_includes result.out, "\ng\n  n\nn b\n    b\ng a\n  a\n"
    end
  end

  private

  def rerun(dir, command, shell = SHELLS.first)
    path = [File.dirname(EXECUTABLE), RbConfig::CONFIG['bindir'], ENV.fetch('PATH', '')].join(File::PATH_SEPARATOR)
    out, err, status = Open3.capture3(ENVIRONMENT.merge('PATH' => path), *shell, command, chdir: dir)
    Result.new(out, err, status.exitstatus)
  end
end
