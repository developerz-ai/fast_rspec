# frozen_string_literal: true

require 'test_helper'
require_relative 'support/command'

# The line printed after a parallel run with a failure, pasted into a shell.
class RSpecCoreReproductionTest < Minitest::Test
  include RSpecCore::Command

  POOLS = Process.respond_to?(:fork) ? %w[fork thread] : %w[thread]
  # bash failing as zsh does on a glob that matches nothing, and zsh where there is one.
  SHELLS = [%w[bash -O failglob -c], (%w[zsh -c] if system('command -v zsh >/dev/null 2>&1'))].compact.freeze

  def test_a_line_of_its_own_for_people_only
    spec = groups('it(%q(a)) { raise %q(x) if i == 2 }')

    command = /The worker with the first failure alone: .* rspec --order defined:\d+ \S*a_spec\.rb\\\[[\d,]*3\\\]/

    each_pool(spec) do |result|
      assert_match(/^Ran in parallel\..* FAST_RSPEC_WORKERS=1, a serial run.*\n#{command}\n\z/, result.out, result.out)
    end
    each_pool(spec, '-fj') { |result| refute_includes result.out, 'Ran in parallel' }
    refute_includes run_spec(spec).out, 'Ran in parallel'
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
        again = rerun(dir, first.out[/alone: (.*)$/, 1])
        numbers = pool == 'fork' ? /RuntimeError:\s+\[(\d+, \d+)\]/ : /RuntimeError:\s+\[(\d+)/
        values = ->(result) { result.out[numbers, 1] }

        refute_nil values.call(first), first.out
        assert_equal values.call(first), values.call(again), again.out
      end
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
      line = first.out[/alone: (.*)$/, 1]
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

  def workers(pool) = { 'FAST_RSPEC_WORKERS' => '3', 'FAST_RSPEC_POOL' => pool }

  # Four groups; `i` is the number of the group.
  def groups(body) = "4.times { |i| RSpec.describe(\"g\#{i}\") { #{body} } }"

  def each_pool(spec, *args)
    POOLS.each { |pool| yield run_spec(spec, *args, env: workers(pool)) }
  end
end
