# frozen_string_literal: true

require 'shellwords'
require 'test_helper'
require_relative 'support/command'

class RSpecCoreParallelTest < Minitest::Test
  include RSpecCore::Command

  POOLS = Process.respond_to?(:fork) ? %w[fork thread] : %w[thread]

  def test_suite_hooks_run_once_per_process
    spec = <<~RUBY
      RSpec.configure do |c|
        c.before(:suite) { File.write('up', "x\n", mode: 'a') }
        c.after(:suite) { File.write('down', "x\n", mode: 'a') }
      end
      6.times { |i| RSpec.describe("g\#{i}") { it('a') { sleep 0.05 } } }
    RUBY
    POOLS.each do |pool|
      with_specs('a_spec.rb' => spec) do |dir|
        rspec(dir, 'a_spec.rb', env: workers(pool))
        runs = pool == 'fork' ? 3 : 1

        assert_equal runs, File.readlines(File.join(dir, 'up')).size
        assert_equal runs, File.readlines(File.join(dir, 'down')).size
      end
    end
  end

  # Workers that are threads get copies of the stubs, so these have to exist before they start.
  def test_every_worker_has_what_before_suite_set_up
    each_pool(<<~RUBY) do |result|
      require 'webmock/rspec'
      RSpec.configure { |c| c.before(:suite) { WebMock.globally_stub_request { { body: 'suite' } } } }
      #{groups("it('a') { sleep 0.05; expect(Net::HTTP.get(URI('http://a.test'))).to eq 'suite' }")}
    RUBY
      assert_includes result.out, '4 examples, 0 failures'
    end
  end

  def test_random_values_follow_the_seed
    spec = "require 'faker'\n#{groups("it('a') { warn Faker::Number.number(digits: 9) }")}"
    each_pool(spec, '--seed', '7') do |first|
      again = run_spec(spec, '--seed', '7', env: workers('thread')) if first.out.include?('4 examples')

      assert_equal 4, first.err.scan(/^\d{9}$/).uniq.size
      assert_equal again.err.scan(/^\d{9}$/).sort, first.err.scan(/^\d{9}$/).sort
    end
  end

  def test_stubs_on_the_described_class_do_not_reach_other_threads
    spec = <<~RUBY
      class Clock; def self.now = :real; end
      RSpec.describe(Clock) { it('stubs') { allow(described_class).to receive(:now).and_return(:fake); sleep 0.2 } }
      6.times { |i| RSpec.describe("g\#{i}") { it('a') { sleep 0.03; expect(Clock.now).to eq :real } } }
    RUBY
    with_specs('a_spec.rb' => spec) do |dir|
      assert_includes rspec(dir, 'a_spec.rb', env: workers('thread')).out, '7 examples, 0 failures'
    end
  end

  def test_error_after_the_suite_is_reported_once
    each_pool("RSpec.configure { |c| c.after(:suite) { raise 'late' } }\n#{groups('it(%q(a)) {}')}") do |result|
      assert_includes result.out, '4 examples, 0 failures, 1 error occurred outside of examples'
      assert_equal 1, result.status
    end
  end

  def test_error_before_the_suite_prevents_it
    each_pool("RSpec.configure { |c| c.before(:suite) { raise 'early' } }\n#{groups('it(%q(a)) {}')}") do |result|
      assert_includes result.out, '0 examples, 0 failures, 1 error occurred outside of examples'
      assert_equal 1, result.status
    end
  end

  # `exit 0` must not make an unfinished run look like a success.
  def test_exit_in_an_example_fails_the_run
    each_pool(groups('it(%q(a)) {}; it(%q(b)) { exit 0 if i == 1 }')) do |result|
      assert_equal 1, result.status
      assert_includes result.out, 'An example called `exit(0)`.'
      assert_includes result.out, '8 examples, 0 failures, 1 error'
    end
  end

  def test_death_of_a_worker_fails_the_run
    skip unless POOLS.include?('fork')

    result = run_spec(groups('it(%q(a)) { exit!(3) if i == 1 }'), env: workers('fork'))

    assert_equal 1, result.status
    assert_includes result.out, 'An error occurred while running ./a_spec.rb[2]'
  end

  def test_death_of_a_worker_that_is_finishing_fails_the_run
    skip unless POOLS.include?('fork')

    result = run_spec("RSpec.configure { |c| c.after(:suite) { exit!(0) } }\n#{groups('it(%q(a)) {}')}",
                      env: workers('fork'))

    assert_equal 1, result.status
    assert_includes result.out, 'while shutting down'
  end

  def test_context_hooks_see_all_examples_of_their_group
    spec = <<~RUBY
      RSpec.describe 'g' do
        before(:context) { @seen = [] }
        after(:context) { puts "seen \#{@seen.size}" }
        8.times { |i| describe("n\#{i}") { it('a') { @seen << i } } }
      end
      RSpec.describe('h') { it('a') {} }
    RUBY
    each_pool(spec) { |result| assert_includes result.out, 'seen 8' }
  end

  # Output of other programs is attributed by redirecting the file descriptor.
  def test_output_appears_where_a_serial_run_prints_it
    spec = groups(%{it(%q(a)) { sleep(0.1 * (3 - i)); $stdout.puts "out\#{i}"; $stderr.puts "err\#{i}" }})
    each_pool(spec) do |result|
      assert_equal %w[out0 out1 out2 out3], result.out.scan(/out\d/)
      assert_equal %w[err0 err1 err2 err3], result.err.scan(/err\d/)
    end
  end

  def test_reproduction_command_is_a_line_of_its_own_for_people_only
    spec = groups('it(%q(a)) { raise %q(x) if i == 2 }')

    each_pool(spec) do |result|
      assert_match(/\ARan in parallel\..* rspec --order defined:\d+ \S*a_spec\.rb\[[\d,]*3\]\n/, result.out.lines.last,
                   result.out)
    end
    each_pool(spec, '-fj') { |result| refute_includes result.out, 'Ran in parallel' }
    refute_includes run_spec(spec).out, 'Ran in parallel'
  end

  def test_status_file_is_written_by_the_parent
    spec = "RSpec.configure { |c| c.example_status_persistence_file_path = 'status.txt' }\n" \
           "#{groups('it(%q(a)) { raise %q(x) if i == 2 }')}"
    POOLS.each do |pool|
      with_specs('a_spec.rb' => spec) do |dir|
        rspec(dir, 'a_spec.rb', env: workers(pool))

        assert_equal %w[passed passed failed passed],
                     File.read(File.join(dir, 'status.txt')).scan(/\| (passed|failed) /).flatten
      end
    end
  end

  def test_third_party_formatter_sees_the_same_events
    spec = <<~RUBY
      class Events
        RSpec::Core::Formatters.register self, :example_group_started, :example_started, :example_failed, :custom
        def initialize(output) = @output = output
        def example_group_started(n) = @output << "group \#{n.group.description}\n"
        def example_started(n) = @output << "start \#{n.example.id}\n"
        def custom(n) = @output << "custom \#{n.value}\n"
        def example_failed(n)
          e = n.exception
          @output << "failed \#{e.class} \#{e.message} \#{e.cause&.message} \#{e.code} \#{n.colorized_message_lines.size}\n"
        end
      end
      class Odd < StandardError
        attr_reader :code
        def initialize(code) = super("odd \#{@code = code}")
      end
      #{groups("it(%q(a)) { RSpec.configuration.reporter.publish(:custom, value: i); begin; raise 'in'; rescue; raise Odd, i; end }")}
    RUBY
    serial = run_spec(spec, '-f', 'Events', '-r', './a_spec').out

    assert_includes serial, 'failed Odd odd 3 in 3'
    each_pool(spec, '-f', 'Events', '-r', './a_spec') { |result| assert_equal serial, result.out }
  end

  # Profilers do this. The parent process never sees such a listener.
  def test_listener_registered_in_a_worker_hears_about_its_examples
    spec = <<~RUBY
      class Counter
        attr_reader :finished
        def initialize = @finished = Thread::Queue.new
        def example_finished(notification) = @finished << notification.example.execution_result.run_time
      end
      RSpec.configure do |c|
        counter = Counter.new
        c.before(:suite) { RSpec.configuration.reporter.register_listener(counter, :example_finished) }
        c.after(:suite) { File.write('count', "\#{counter.finished.size}\n", mode: 'a') }
      end
      #{groups('it(%q(a)) {}')}
    RUBY
    POOLS.each do |pool|
      with_specs('a_spec.rb' => spec) do |dir|
        rspec(dir, 'a_spec.rb', env: workers(pool))

        assert_equal 4, File.readlines(File.join(dir, 'count')).sum(&:to_i)
      end
    end
  end

  def test_reproduction_command_repeats_the_random_values
    spec = "require 'faker'\n" \
           "#{groups('it(%q(a)) { v = [Faker::Number.number(digits: 9), rand(10**9)]; raise v.inspect if i == 2 }')}"
    POOLS.each do |pool|
      with_specs('a_spec.rb' => spec) do |dir|
        first = rspec(dir, 'a_spec.rb', env: workers(pool))
        again = rerun(dir, first.out[/alone: (.*)$/, 1])
        values = ->(result) { result.out[/RuntimeError:\s+\[(\d+), (\d+)\]/, pool == 'fork' ? 0 : 1] }

        refute_nil values.call(first), first.out
        assert_equal values.call(first), values.call(again), again.out
      end
    end
  end

  # Not the order of a serial run: the worker's, which takes the longest units first.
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

  def test_custom_event_on_threads_keeps_its_values
    spec = <<~RUBY
      class Calls
        RSpec::Core::Formatters.register self, :custom
        def initialize(output) = @output = output
        def custom(n) = @output << "called \#{n.value.call}\n"
      end
      #{groups('it(%q(a)) { RSpec.configuration.reporter.publish(:custom, value: -> { i }) }')}
    RUBY
    serial = run_spec(spec, '-f', 'Calls', '-r', './a_spec').out

    assert_includes serial, 'called 3'
    assert_equal serial, run_spec(spec, '-f', 'Calls', '-r', './a_spec', env: workers('thread')).out
  end

  # Within a unit, as in a serial run, nothing runs after the failure that meets the limit.
  def test_fail_fast_stops_the_unit_of_the_failure
    skip unless POOLS.include?('fork')

    spec = groups(%{it(%q(a)) { raise 'x' if i == 1 }; it(%q(b)) { File.write("b\#{i}", '') }})
    with_specs('a_spec.rb' => spec) do |dir|
      result = rspec(dir, 'a_spec.rb', '--fail-fast', env: workers('fork'))

      assert_includes result.out, '1 failure'
      refute_path_exists File.join(dir, 'b1'), 'ran an example after the failure'
      assert_path_exists File.join(dir, 'b0')
    end
  end

  # The worker whose `before(:suite)` failed ran none of its examples.
  def test_error_before_the_suite_in_any_worker_fails_the_run
    skip unless POOLS.include?('fork')

    spec = <<~RUBY
      RSpec.configure do |c|
        c.before(:suite) do
          File.open('first', File::WRONLY | File::CREAT | File::EXCL).close
        rescue Errno::EEXIST
          sleep 0.5
          raise 'early'
        end
      end
      12.times { |i| RSpec.describe("g\#{i}") { it('a') { sleep 0.1 } } }
    RUBY
    result = run_spec(spec, env: workers('fork'))

    assert_equal 1, result.status
    assert_includes result.out, 'error occurred outside of examples'
    assert_includes result.out, 'early'
  end

  def test_metadata_a_forked_example_deletes_is_gone
    skip unless POOLS.include?('fork')

    spec = <<~RUBY
      class Keys
        RSpec::Core::Formatters.register self, :example_finished
        def initialize(output) = @output = output
        def example_finished(n) = @output << "foo \#{n.example.metadata.key?(:foo)}\n"
      end
      #{groups('it(%q(a), foo: 1) { |example| example.metadata.delete(:foo) }')}
    RUBY
    serial = run_spec(spec, '-f', 'Keys', '-r', './a_spec').out

    assert_includes serial, 'foo false'
    assert_equal serial, run_spec(spec, '-f', 'Keys', '-r', './a_spec', env: workers('fork')).out
  end

  private

  # Runs a printed reproduction command.
  def rerun(dir, command)
    words = Shellwords.split(command)
    env = words.take_while { |word| word.include?('=') }.to_h { |word| word.split('=', 2) }
    rspec(dir, *words.drop(env.size + 1), env: env)
  end

  def workers(pool) = { 'FAST_RSPEC_WORKERS' => '3', 'FAST_RSPEC_POOL' => pool }

  # Four groups; `i` is the number of the group.
  def groups(body) = "4.times { |i| RSpec.describe(\"g\#{i}\") { #{body} } }"

  def each_pool(spec, *args)
    POOLS.each { |pool| yield run_spec(spec, *args, env: workers(pool)) }
  end
end
