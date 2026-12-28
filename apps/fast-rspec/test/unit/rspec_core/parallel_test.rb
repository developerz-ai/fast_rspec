# frozen_string_literal: true

require 'test_helper'
require 'timeout'
require_relative 'support/command'
require_relative 'support/pools'

class RSpecCoreParallelTest < Minitest::Test
  include RSpecCore::Command
  include RSpecCore::Pools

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

  # For suites whose files share a directory, a port or the like.
  def test_exclusive_groups_and_examples_run_alone
    spec = <<~RUBY
      RSpec.configure do |c|
        c.around do |example|
          running = "run \#{example.full_description}"
          File.write(running, '')
          sleep 0.05
          example.metadata[:alone] = Dir['run*'].size == 1
          example.run
          File.delete(running)
        end
      end
      4.times { |i| RSpec.describe("g\#{i}") { it('a') {} } }
      RSpec.describe('group', exclusive: true) { it('a') { |e| expect(e.metadata[:alone]).to be true } }
      RSpec.describe('group with one') { it('a', exclusive: true) { |e| expect(e.metadata[:alone]).to be true } }
    RUBY
    each_pool(spec) { |result| assert_includes result.out, '6 examples, 0 failures' }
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
    spec = "RSpec.configure { |c| c.after(:suite) { raise 'late' } }\n#{groups('it(%q(a)) {}')}"
    each_pool(spec, '--error-exit-code', '9') do |result|
      assert_includes result.out, '4 examples, 0 failures, 1 error occurred outside of examples'
      assert_equal 9, result.status
    end
  end

  def test_error_before_the_suite_prevents_it
    each_pool("RSpec.configure { |c| c.before(:suite) { raise 'early' } }\n#{groups('it(%q(a)) {}')}") do |result|
      assert_includes result.out, '0 examples, 0 failures, 1 error occurred outside of examples'
      assert_equal 1, result.status
    end
  end

  # The handlers of the parent must not run in a worker, whatever happens to the worker's own.
  def test_an_exit_handler_that_raises_where_warnings_do_too
    skip unless POOLS.include?('fork')

    spec = <<~RUBY
      def Warning.warn(*, **) = raise('a warning')
      at_exit { puts "handler of \#{Process.pid == PARENT ? 'the parent' : 'the parent in a worker'}" }
      PARENT = Process.pid
      #{groups('it(%q(a)) { at_exit { raise %q(late) } if i == 1 }')}
    RUBY
    out = run_spec(spec, env: workers('fork')).out

    assert_equal ['handler of the parent'], out.scan(/^handler of .*/)
  end

  # `exit 0` must not make an unfinished run look like a success.
  def test_exit_in_an_example_fails_the_run
    each_pool(groups('it(%q(a)) {}; it(%q(b)) { exit 0 if i == 1 }')) do |result|
      assert_equal 1, result.status
      assert_includes result.out, %( while running ./a_spec.rb[2]\nThe example ./a_spec.rb:1 "g1 b" called `exit(0)`.\n)
      assert_includes result.out, '8 examples, 0 failures, 1 error'
    end
  end

  def test_exit_in_a_hook_is_not_laid_at_the_door_of_an_example
    each_pool(groups('after(:context) { exit 0 if i == 1 }; it(%q(a)) {}')) do |result|
      assert_match(/ while running \S+\[2\]\nA hook of the group called `exit\(0\)`\.$/, result.out)
    end
  end

  def test_death_of_a_worker_fails_the_run
    skip unless POOLS.include?('fork')

    result = run_spec(groups('it(%q(a)) { exit!(3) if i == 1 }'), env: workers('fork'))

    assert_equal 1, result.status
    assert_includes result.out, 'An error occurred while running ./a_spec.rb[2] (./a_spec.rb:1 "g1 a")'
  end

  # No example keeps this one to itself. The worker goes on with b, once c keeps the other one busy.
  def test_what_came_before_an_exception_that_ends_a_unit_is_not_taken_for_the_next
    files = { 'a_spec.rb' => "RSpec.describe('a') { it('passes') {}; it('ends it') { raise NoMemoryError } }",
              'b_spec.rb' => "RSpec.describe('b') { it('passes') {} }",
              'c_spec.rb' => "RSpec.describe('c') { it('passes') { sleep 1 } }" }
    run = with_specs(files) { |dir| rspec(dir, *files.keys, env: { 'FAST_RSPEC_WORKERS' => '2' }) }

    assert_equal 1, run.status
    assert_includes run.out, '2 examples, 0 failures, 1 error occurred outside of examples'
    refute_includes run.err, 'NoMethodError'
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
end

class RSpecCoreForkDrainTest < Minitest::Test
  include RSpecCore::Command
  include RSpecCore::Pools

  DRAIN_SPEC = <<~'RUBY'
    require 'fileutils'
    require 'timeout'
    Dir.mkdir('shared')
    File.write('shared/data', 'prefork')
    local = []
    record = ->(*fields) { File.write('events', "#{fields.join(' ')}\n", mode: 'a') }
    read = lambda do |phase|
      raise 'lost the prefork data' unless File.read('shared/data') == 'prefork'
      local << phase
      record.call('read', Process.pid, phase)
    end
    wait_for = ->(path) { Timeout.timeout(10) { sleep(0.01) until File.exist?(path) } }

    reporter = nil
    RSpec.configure do |c|
      c.before(:suite) { reporter = RSpec.configuration.reporter }
      c.after { record.call('final') if local.last == 'confirmed' }
      c.after(:suite) do
        raise 'not the original reporter' unless reporter.equal?(RSpec.configuration.reporter)

        File.open('in_hook', File::WRONLY | File::CREAT | File::EXCL) do
          begin
            record.call('begin', Process.pid, *local)
            if File.directory?('shared')
              sleep 0.1 # widen the check-then-remove window without serializing the hooks ourselves
              FileUtils.remove_entry('shared')
            end
            record.call('end', Process.pid, *local)
          ensure
            File.delete('in_hook')
          end
        end
      end
    end

    RSpec.describe('ordinary') do
      it('reads') do
        read.call('ordinary')
        FileUtils.touch('ordinary-entered')
        wait_for.call('attempted')
      end
    end
    RSpec.describe('confirmation') do
      it('fails only on its first read') do
        if File.exist?('attempted')
          read.call('confirmed')
        else
          wait_for.call('ordinary-entered')
          read.call('first')
          FileUtils.touch('attempted')
          raise 'intentional first failure'
        end
      end
    end
    RSpec.describe('exclusive', exclusive: true) { it('reads') { read.call('exclusive') } }
  RUBY

  def test_fork_teardown_waits_for_exclusive_work_and_confirmation
    skip unless POOLS.include?('fork')

    with_specs('a_spec.rb' => DRAIN_SPEC) do |dir|
      env = workers('fork').merge('FAST_RSPEC_WORKERS' => '2', 'FAST_RSPEC_CONFIRM' => '1')
      result = rspec(dir, 'a_spec.rb', '--order', 'defined', env: env, clashes: true)

      assert_confirmed_run(result)
      refute_path_exists File.join(dir, 'shared')
      assert_drained_workers(File.readlines(File.join(dir, 'events'), chomp: true).map(&:split))
    end
  end

  MANY_CONFIRMATIONS = <<~'RUBY'
    require 'fileutils'
    File.write('shared', 'data')
    RSpec.configure do |c|
      c.before(:suite) { File.write('boots', "#{Process.pid}\n", mode: 'a') }
      c.after(:suite) { FileUtils.rm_f('shared') }
    end
    8.times do |i|
      RSpec.describe("group #{i}") do
        it('passes on confirmation') do
          expect(File.read('shared')).to eq('data')
          path = "attempt-#{i}"
          attempted = File.exist?(path)
          File.write(path, '')
          expect(attempted).to be true
        end
      end
    end
  RUBY

  def test_many_confirmations_keep_shared_resources_and_report_every_group
    skip unless POOLS.include?('fork')

    with_specs('a_spec.rb' => MANY_CONFIRMATIONS) do |dir|
      env = workers('fork').merge('FAST_RSPEC_WORKERS' => '2', 'FAST_RSPEC_CONFIRM' => '1')
      result = rspec(dir, 'a_spec.rb', '--order', 'defined', env: env, clashes: true)

      assert_equal 0, result.status, result.out + result.err
      assert_includes result.out, '8 examples, 0 failures'
      assert_confirmation_cleanup(dir)
    end
  end

  SIGNAL_SPEC = <<~'RUBY'
    require 'timeout'
    mark = ->(name) { File.write("#{name}.#{Process.pid}", '') }
    RSpec.configure do |c|
      c.before(:suite) { mark.call('boot') }
      c.after(:suite) do
        mark.call('cleanup')
        if ENV['SLOW_CLEANUP']
          sleep 4
        elsif ENV['CLEANUP_BARRIER']
          Timeout.timeout(10) { sleep 0.01 until Dir['cleanup.*'].size == 8 }
        end
        mark.call('down')
      end
    end
    8.times do |i|
      RSpec.describe("group #{i}") do
        it('runs') do
          mark.call('running')
          Timeout.timeout(10) { sleep 0.01 until Dir['running.*'].size == 8 }
          if ENV['LONG_EXAMPLE']
            sleep 4
          elsif i == 7 && !ENV['DRAIN']
            sleep 30
          end
          mark.call('done')
        end
      end
    end
  RUBY

  def test_sigterm_releases_parked_workers_together
    signal_run('TERM', { 'CLEANUP_BARRIER' => '1' }) do |dir, status|
      assert_equal Signal.list.fetch('TERM'), status.termsig
      assert_equal 8, Dir.glob('down.*', base: dir).size
    end
  end

  def test_first_interrupt_waits_for_long_examples
    signal_run('INT', { 'LONG_EXAMPLE' => '1' }) do |dir, status|
      refute_predicate status, :success?
      counts = %w[done down].map { |kind| Dir.glob("#{kind}.*", base: dir).size }

      assert_equal [8, 8], counts
    end
  end

  def test_sigterm_during_serial_drain_releases_the_other_workers
    signal_run('TERM', { 'DRAIN' => '1', 'CLEANUP_BARRIER' => '1' }, ready: 'cleanup') do |dir, status|
      assert_equal Signal.list.fetch('TERM'), status.termsig
      assert_equal 8, Dir.glob('down.*', base: dir).size
    end
  end

  def test_second_interrupt_cancels_parked_cleanup
    signal_run('INT', { 'SLOW_CLEANUP' => '1', 'LONG_EXAMPLE' => '1' }, ready: 'cleanup', twice: true) do |dir, status|
      refute_predicate status, :success?
      assert_empty Dir.glob('down.*', base: dir)
    end
  end

  private

  def assert_confirmation_cleanup(dir)
    assert_operator File.readlines(File.join(dir, 'boots')).size, :<=, 4
    refute_path_exists File.join(dir, 'shared')
  end

  def signal_run(signal, extra = {}, ready: 'running', twice: false)
    skip unless POOLS.include?('fork')

    with_specs('a_spec.rb' => SIGNAL_SPEC) do |dir|
      run_signalled_fixture(dir, signal, extra, ready, twice) { |status| yield dir, status }
    end
  end

  def run_signalled_fixture(dir, signal, extra, ready, twice)
    env = ENVIRONMENT.merge('FAST_RSPEC_WORKERS' => '8', 'FAST_RSPEC_POOL' => 'fork', **extra)
    redirects = { chdir: dir, pgroup: true, %i[out err] => File.join(dir, 'output') }
    pid = Process.spawn(env, RbConfig.ruby, EXECUTABLE, 'a_spec.rb', **redirects)
    Timeout.timeout(20) do
      count = ready == 'running' ? 8 : 1
      sleep 0.01 until Dir.glob("#{ready}.*", base: dir).size >= count
      Process.kill(signal, pid)
      if twice
        sleep 0.1
        Process.kill(signal, pid)
      end
      yield Process.wait2(pid).last

      assert_no_fixture_workers(dir)
    end
  rescue Timeout::Error
    flunk "fixture timed out: #{Dir.children(dir)}\n#{File.read(File.join(dir, 'output'))}"
  ensure
    kill_fixture(pid) if pid
  end

  def assert_no_fixture_workers(dir)
    Dir.glob('boot.*', base: dir).each do |file|
      pid = file.split('.').last.to_i
      assert_raises(Errno::ESRCH) { Process.kill(0, pid) }
    end
  end

  def kill_fixture(pid)
    Process.kill('KILL', -pid)
  rescue Errno::ESRCH
    nil
  end

  def assert_confirmed_run(result)
    assert_equal 0, result.status, result.out + result.err
    assert_includes result.out, '3 examples, 0 failures'
    assert_includes result.out + result.err, 'passed alone'
  end

  def assert_drained_workers(events)
    reads, hooks = events.partition { |kind, *| kind == 'read' }

    assert_equal %w[ordinary first exclusive confirmed], reads.map(&:last)
    assert_equal 4, reads.map { |_, pid, _| pid }.uniq.size
    expected_prefix = [*reads, ['final']]

    assert_equal expected_prefix, events.take(expected_prefix.size), 'a hook started before the final example finished'
    expected = reads.map { |_, *worker| [['begin', *worker], ['end', *worker]] }

    assert_equal expected.sort, hooks.drop(1).each_slice(2).to_a.sort, 'hooks overlapped or lost worker-local state'
  end
end
