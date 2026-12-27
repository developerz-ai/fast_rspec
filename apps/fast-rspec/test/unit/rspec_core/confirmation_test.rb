# frozen_string_literal: true

require 'json'
require 'test_helper'
require_relative 'support/command'

# What failed in a parallel run runs again, alone, and that result counts.
class RSpecCoreConfirmationTest < Minitest::Test
  include RSpecCore::Command

  FORK = Process.respond_to?(:fork)
  POOLS = FORK ? %w[fork thread] : %w[thread]

  # True only for the first process or thread that asks for this name.
  FIRST = "def first?(name); Dir.mkdir(name.to_s) && true; rescue Errno::EEXIST; false; end\n"

  # `g1`, `g3` want the same file for a while; `i` is the number of the group.
  SHARING = <<~RUBY
    4.times do |i|
      RSpec.describe("g\#{i}") do
        it('a') do
          next unless i.odd?

          File.open('shared', File::CREAT | File::EXCL).close
          sleep 0.3
          File.delete('shared')
        end
      end
    end
  RUBY

  # In four lines, one of them for each group.
  def test_groups_that_get_in_each_others_way_pass_and_are_named
    each_pool(SHARING) do |result|
      assert_equal 0, result.status
      assert_includes result.out, '4 examples, 0 failures'
      assert_match(<<~TEXT.then { |text| /^#{text}\z/ }, result.out, result.out)
        Failed with other tests around, passed alone:
          \\S+\\[[24]\\]: g[13] a: Errno::EEXIST: .*shared
        They share a file.* FAST_RSPEC_WORKERS=1 .*(?:
        .* if it fails, tests that ran before it\\.
        Reproduce: .*FAST_RSPEC_SEQUENCE=.*)?
      TEXT
    end
  end

  # The text of such an error is another one each time.
  def test_an_error_in_a_hook_that_names_an_object_has_not_passed
    hook = 'after(:context) { raise Object.new.inspect if i == 1 }'
    spec = "4.times { |i| RSpec.describe(i.to_s) { #{hook}; it('a') {} } }"
    each_pool(spec) do |result|
      assert_equal 1, result.status
      refute_includes result.out, 'passed alone'
    end
  end

  def test_the_next_run_keeps_them_apart
    POOLS.each do |pool|
      with_specs('a_spec.rb' => SHARING, 'tmp/x' => '') do |dir|
        first = rspec(dir, 'a_spec.rb', env: workers(pool).merge('CI' => nil), clashes: true)
        again = rspec(dir, 'a_spec.rb', env: workers(pool))

        assert_includes first.out, 'will run last from now on'
        assert_equal ['....'], again.out.scan(/^[.F]+$/)
      end
    end
  end

  def test_the_output_for_machines_is_that_of_a_serial_run
    serial = run_spec(SHARING, '-fj').normalized
    each_pool(SHARING, '-fj') do |result|
      assert_equal serial, result.normalized
      assert_includes result.err, 'passed alone'
    end
  end

  # Each fails in its own way, once.
  WAYS = <<~RUBY
    RSpec.describe('context hook') { before(:context) { raise 'x' if first?(1) }; it('a') {}; it('b') {} }
    RSpec.describe('hook after') { after(:context) { raise 'x' if first?(2) }; it('a') {} }
    RSpec.describe('aggregate', :aggregate_failures) { it('a') { 2.times { expect(first?(3)).to be false } } }
    RSpec.describe('fixed') { it('a') { again = !first?(4); pending('why'); raise 'x' if again } }
    RSpec.describe('exit') { it('a') { exit(3) if first?(5) }; it('b') {} }
    RSpec.describe('name') { it { expect(first?(6)).to be false } }
    RSpec.describe('skip') { it('a') { skip('later') unless first?(7); raise 'x' } }
    RSpec.describe('metadata') { it('a') { |e| raise 'x' if e.metadata[:seen]; e.metadata[:seen] = 1; raise 'y' if first?(8) } }
  RUBY

  def test_every_kind_of_failure_is_confirmed
    each_pool("#{FIRST}#{WAYS}") do |result|
      assert_equal [0, '10 examples, 0 failures, 2 pending'], [result.status, result.out[/^\d+ examples.*/]], result.out
      named = result.out[/^Failed with.*/m].scan(/^  \S+\[\d\]: (.+)/).flatten

      assert_equal [8, %w[fixed skip]], [named.size, named.grep(/ a \(pending when alone\)/).map { |name| name[/\w+/] }]
      refute_includes result.out, 'outside of examples'
    end
  end

  # `once` finds in its second run what it has left behind in the first, which is not its fault.
  def test_only_an_example_that_fails_both_times_has_failed
    spec = <<~RUBY
      #{FIRST}
      RSpec.describe('g') do
        it('once') { |e| e.metadata[:x] = 1; Dir.mkdir('left') }
        it('quick') { Dir.mkdir('behind') }
        it('clash') { raise 'x' if first?(1) }
        it('real') { raise 'y' if ENV['REAL'] }
      end
      RSpec.describe('h') { it('a') {} }
    RUBY
    { nil => 0, '1' => 1 }.each do |real, failures|
      each_pool(spec, env: { 'REAL' => real }) do |result|
        assert_includes result.out, "5 examples, #{failures} failure"
        assert_match(/^  \S+\[1\]: g clash: RuntimeError: x$/, result.out)
        refute_includes result.out, 'Reproduce' # it has just passed alone, or come back
      end
    end
  end

  def test_an_example_that_kills_its_worker_runs_again
    skip unless FORK

    spec = "#{FIRST}#{groups('it(%q(a)) { exit!(3) if i == 1 && first?(1) }')}"
    result = run_spec(spec, env: workers('fork'), clashes: true)

    assert_equal 0, result.status
    assert_match(/^  \S+\[2\]: worker \d died .*exit 3/, result.out)
  end

  # Without a second run the first result counts, and that is a crash.
  def test_an_example_that_kills_its_worker_has_failed_where_nothing_runs_again
    skip unless FORK

    spec = "#{FIRST}#{groups('it(%q(a)) { exit!(3) if i == 1 && first?(1) }')}"
    result = run_spec(spec, env: workers('fork').merge('FAST_RSPEC_CONFIRM' => '0'))

    assert_equal 1, result.status
    assert_match(/^An error occurred while running \S+\[2\].*\nworker \d died .*exit 3/, result.out)
    assert_match(/ of the first failure had run\..*\nReproduce: .*SEQUENCE=\S*a_spec\.rb\S*2/, result.out)
  end

  # Every worker but one fails before it has run anything.
  def test_a_suite_hook_that_only_one_worker_gets_through
    skip unless FORK

    spec = <<~RUBY
      RSpec.configure do |c|
        c.before(:suite) { File.open('port', File::CREAT | File::EXCL).close; at_exit { File.delete('port') } }
      end
      #{groups('it(%q(a)) { sleep 0.1 }')}
    RUBY
    result = run_spec(spec, env: workers('fork'), clashes: true)

    assert_equal 0, result.status, result.out
    assert_includes result.out, '4 examples, 0 failures'
    refute_includes result.out, 'outside of examples'
  end

  def test_fail_fast_goes_on_after_a_false_alarm_and_ends_after_a_real_failure
    spec = <<~RUBY
      #{FIRST}
      20.times { |i| RSpec.describe("g\#{i}") { it('a') { sleep 0.05; raise 'x' if i == 9 || (i == 1 && first?(i)) } } }
    RUBY
    each_pool(spec, '--fail-fast') do |result|
      assert_equal [1, '.........F'], [result.status, result.out[/^[.F]+$/]]
      assert_includes result.out, '10 examples, 1 failure'
      assert_match(/^  \S+\[2\]: g1 a: RuntimeError: x$/, result.out)
    end
  end

  def test_only_what_failed_again_is_there_for_only_failures
    spec = <<~RUBY
      RSpec.configure { |c| c.example_status_persistence_file_path = 'status.txt' }
      #{FIRST}#{groups('it(%q(a)) { raise %q(x) if i == 2 || first?(i) }')}
    RUBY
    POOLS.each do |pool|
      with_specs('a_spec.rb' => spec) do |dir|
        rspec(dir, 'a_spec.rb', env: workers(pool), clashes: true)

        assert_equal %w[passed passed failed passed],
                     File.read(File.join(dir, 'status.txt')).scan(/\| (passed|failed) /).flatten
        assert_includes rspec(dir, 'a_spec.rb', '--next-failure', env: workers(pool)).out, '1 example, 1 failure'
      end
    end
  end

  # As rspec-retry does it: the second run has all its attempts, too.
  def test_examples_that_are_retried
    spec = <<~RUBY
      #{FIRST}
      RSpec.configure do |c|
        c.around(:each, :retry) do |example|
          example.run
          next unless example.exception

          example.example.instance_variable_set(:@exception, nil)
          example.example.example_group_instance.instance_variable_set(:@__memoized, nil)
          example.run
        end
      end
      #{groups('it(%q(a), :retry) { raise %q(x) if i == 1 && 3.times.any? { |n| first?(n) } }')}
    RUBY
    each_pool(spec) do |result|
      assert_includes result.out, '4 examples, 0 failures'
      assert_equal 1, result.out.scan(/^  \S+\[2\]: g1 a: RuntimeError: x$/).size
    end
  end

  # The groups wait for the second one, as a failure in the only worker so far would be that of a serial run.
  def test_switched_off_a_first_failure_is_final
    failing = 'first = first?(i); 500.times { File.exist?(%q(1)) ? break : sleep(0.01) }; raise %q(x) if first'
    files = { 'a_spec.rb' => "#{FIRST}#{groups("it(%q(a)) { #{failing} }")}",
              'off.rb' => 'FastRspec.configure { |config| config.confirm_failures = false }' }
    [[{ 'FAST_RSPEC_CONFIRM' => '0' }], [{}, '-r', './off.rb']].product(POOLS) do |(off, *args), pool|
      result = with_specs(files) { |dir| rspec(dir, *args, 'a_spec.rb', env: workers(pool).merge(off), clashes: true) }

      assert_includes result.out, '4 examples, 4 failures'
      assert_match(/ If it passes, tests in other workers were involved\. .*\nReproduce: /, result.out)
    end
  end

  # Five in a row are enough, or fewer if they take long.
  def test_failures_without_a_second_run_are_counted
    each_pool("9.times { |i| RSpec.describe(\"g\#{i}\") { it('a') { raise 'x' } } }") do |result|
      assert_includes result.out, '9 examples, 9 failures'
      assert_match(/ 9 failures$(?!.*Reproduce).*^[4-8] more groups or classes failed and did not run again, /m,
                   result.out)
    end
  end

  # Whose machines have to keep the log they share.
  def test_a_partition_confirms_but_does_not_learn
    with_specs('a_spec.rb' => SHARING, 'tmp/x' => '') do |dir|
      env = workers(POOLS.first).merge('FAST_RSPEC_PARTITION' => '1/1')
      result = rspec(dir, 'a_spec.rb', env: env, clashes: true)

      assert_includes result.out, '4 examples, 0 failures'
      assert_includes result.out, 'passed alone:'
      refute_path_exists File.join(dir, 'tmp/fast_rspec/runtime.log')
    end
  end

  # The output must not look like that of a run in which all is well.
  def test_a_formatter_that_raises
    formatter = <<~RUBY
      class Broken < RSpec::Core::Formatters::ProgressFormatter
        RSpec::Core::Formatters.register self, :example_passed
        def example_passed(*) = raise('no ink')
      end
      RSpec.configure { |config| config.formatter = Broken }
    RUBY
    POOLS.each do |pool|
      result = run_spec("#{formatter}#{groups('it(%q(a)) {}')}", env: workers(pool))

      refute_equal 0, result.status
      assert_includes result.out, 'An error occurred while reporting the results'
      assert_includes result.out, 'RuntimeError: no ink'
    end
  end

  # It looks for the order in which something fails, and the example alone would pass.
  def test_bisect_is_not_confused
    spec = groups('it(%q(a)) { raise %q(x) if i == 3 && $left; $left = true if i == 1 }')
    result = run_spec(spec, '--bisect', env: workers(POOLS.first))

    assert_match(/^The minimal reproduction command is:\n  rspec \S*a_spec.rb\[2:1,4:1\]/, result.out)
  end

  # The run ends in the middle of the second attempt, which then says nothing.
  def test_an_interrupted_second_run_leaves_the_first_result
    spec = "#{FIRST}#{groups(<<~RUBY)}"
      it('a') { next unless i == 1; raise 'known' if first?(1); Process.kill('INT', PARENT); sleep 0.5 }
      it('b') { raise 'second' if i == 1 }
    RUBY
    POOLS.each do |pool|
      result = run_spec("PARENT = Process.pid\n#{spec}", env: workers(pool))

      assert_equal 1, result.status
      assert_includes result.out, 'known'
      assert_includes result.out, '8 examples, 2 failures'
    end
  end

  private

  def workers(pool) = { 'FAST_RSPEC_WORKERS' => '3', 'FAST_RSPEC_POOL' => pool }

  # Four groups; `i` is the number of the group.
  def groups(body) = "4.times { |i| RSpec.describe(\"g\#{i}\") { #{body} } }"

  def each_pool(spec, *args, env: {})
    POOLS.each { |pool| yield run_spec(spec, *args, env: workers(pool).merge(env), clashes: true) }
  end
end
