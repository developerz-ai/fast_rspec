# frozen_string_literal: true

require 'test_helper'
require_relative 'support/command'

# What runs where and when, and how a run ends early.
class RSpecCoreParallelScheduleTest < Minitest::Test
  include RSpecCore::Command

  POOLS = Process.respond_to?(:fork) ? %w[fork thread] : %w[thread]

  # Upstream finishes the example that is running, and so does every worker. The units after a gap
  # are reported too: here the first group has nothing to report yet.
  def test_an_interrupt_ends_each_worker_after_its_example
    spec = <<~RUBY
      RSpec.describe('g0') { before(:context) { sleep 1.5 }; it('a') { File.write('late', '') } }
      RSpec.describe('g1') { it('a') { File.write('up', ''); sleep 1.5 }; it('b') { File.write('late', '') } }
    RUBY
    POOLS.each do |pool|
      with_specs('a_spec.rb' => spec) do |dir|
        result = interrupted(dir, 'up', 'a_spec.rb', env: workers(pool))

        assert_includes result.err, 'RSpec is shutting down'
        assert_includes result.out, '1 example, 0 failures'
        assert_equal [1, false], [result.status, File.exist?(File.join(dir, 'late'))]
      end
    end
  end

  # What a worker prints is kept in files that have no name, or one that is killed would leave them.
  def test_a_worker_that_is_killed_while_it_starts_leaves_no_file
    skip unless Process.respond_to?(:fork)

    spec = <<~RUBY
      killer = Module.new do
        def reopen(*) = File.exist?('died') ? super : File.write('died', '') && Process.kill('KILL', Process.pid)
      end
      $stdout.singleton_class.prepend(killer)
      2.times { |i| RSpec.describe(i.to_s) { it('a') { sleep 0.1 } } }
    RUBY
    with_specs('a_spec.rb' => spec) do |dir|
      Dir.mkdir(tmp = File.join(dir, 'tmp'))
      rspec(dir, 'a_spec.rb', env: { 'TMPDIR' => tmp, 'FAST_RSPEC_WORKERS' => '2' }, clashes: true)

      assert_path_exists File.join(dir, 'died')
      assert_empty Dir.children(tmp)
    end
  end

  # A CI job that hangs until its time is up still shows what has failed by then, as upstream does.
  def test_a_run_that_is_terminated_reports_what_it_has
    skip unless POOLS.include?('fork')

    spec = <<~RUBY
      RSpec.describe('g0') { it('a') { sleep } }
      RSpec.describe('g1') { it('a') { raise 'known' } }
      RSpec.describe('g2') { it('a') { File.write('up', ''); sleep } }
    RUBY
    with_specs('a_spec.rb' => spec) do |dir|
      env = workers('fork').merge('FAST_RSPEC_WORKERS' => '2')
      result = interrupted(dir, 'up', 'a_spec.rb', env: env, signal: 'TERM')

      assert_includes result.out, 'known'
      assert_includes result.out, '1 example, 1 failure'
      assert_equal 'TERM', result.status
    end
  end

  # By our own log, or by the status file where there is no tmp/ to keep a log in.
  def test_what_failed_last_time_runs_first_and_is_reported_where_it_was
    spec = <<~RUBY
      RSpec.configure { |c| c.example_status_persistence_file_path = 'status.txt' if ENV['STATUS'] }
      9.times { |i| RSpec.describe("g\#{i}") { it('a') { File.write('order', i, mode: 'a'); sleep 0.1; raise 'x' if i == 7 } } }
    RUBY
    POOLS.product([{ 'tmp/x' => '' }, {}]).each do |pool, files|
      with_specs('a_spec.rb' => spec, **files) do |dir|
        env = workers(pool).merge('STATUS' => files.empty? ? '1' : nil)
        outputs = Array.new(2) do
          FileUtils.rm_f(File.join(dir, 'order'))
          rspec(dir, 'a_spec.rb', '--order', 'rand:3', env: env).out[/^[.F]+$/]
        end

        assert_equal %w[........F], outputs.uniq
        assert_includes File.read(File.join(dir, 'order'))[0, 3], '7'
      end
    end
  end

  # In the usual order nothing comes after the group that leaves something behind, however long it
  # takes and however many examples it has: with a runtime log or without.
  def test_what_a_group_leaves_behind_is_not_there_for_those_before_it
    clean = 'RSpec.describe("%s") { it("a") { expect($left).to be_nil; sleep 0.08 } }'
    files = ('a'..'h').to_h { |name| ["#{name}_spec.rb", format(clean, name)] }
    files['z_spec.rb'] = 'RSpec.describe("z") { 6.times { |i| it(i.to_s) { sleep 0.05; $left = true } } }'
    with_specs('tmp/x' => '', **files) do |dir|
      2.times do
        results = POOLS.map { |pool| rspec(dir, *files.keys, env: workers(pool).merge('FAST_RSPEC_WORKERS' => '2')) }

        results.each { |result| assert_includes result.out, '14 examples, 0 failures' }
      end
    end
  end

  def test_a_group_is_divided_only_if_its_examples_are_in_random_order
    spec = "RSpec.describe('g') { 9.times { |i| it(i.to_s) { warn \"in \#{Process.pid}\"; sleep 0.1 } } }\n" \
           "RSpec.describe('h') { it('a') {} }"
    { 'defined' => 1, 'rand:3' => 3 }.each do |order, processes|
      result = run_spec(spec, '--order', order, env: workers(POOLS.first))

      assert_includes result.out, '10 examples, 0 failures'
      assert_equal processes, result.err.scan(/^in \d+/).uniq.size if POOLS.first == 'fork'
    end
  end

  # The second group keeps one worker busy, so the other goes from the first to the third.
  def test_an_expectation_in_a_hook_does_not_name_an_example_of_another_group
    spec = <<~RUBY
      RSpec.describe('g0') { around { |example| example.run; expect(1).to eq 2 }; it('a') {} }
      RSpec.describe('g1') { it('a') { sleep 0.5 } }
      RSpec.describe('g2') { subject { raise 'x' }; it { is_expected.to eq 1 } }
    RUBY
    POOLS.each do |pool|
      env = { 'FAST_RSPEC_WORKERS' => '2', 'FAST_RSPEC_POOL' => pool, 'FAST_RSPEC_CONFIRM' => '0' }

      assert_match(/^\S*:3:example at /, run_spec(spec, '-f', 'f', '--order', 'defined', env: env).out)
    end
  end

  def test_no_directory_for_temporary_files
    result = run_spec(groups('it(%q(a)) { puts %q(printed) }'), env: workers('fork').merge('TMPDIR' => '/nonexistent'))

    assert_includes result.out, '4 examples, 0 failures'
    assert_equal 4, result.out.scan('printed').size
  end

  private

  # Interrupts only the parent, as a terminal does not, once the file exists.
  def interrupted(dir, file, *, env:, signal: 'INT')
    out, err = %w[out err].map { |name| File.join(dir, name) }
    pid = Process.spawn(ENVIRONMENT.merge(env), RbConfig.ruby, EXECUTABLE, *, chdir: dir, out: out, err: err)
    early = nil
    sleep 0.05 until File.exist?(File.join(dir, file)) || (early = Process.wait2(pid, Process::WNOHANG))
    flunk "ended before it was interrupted: #{early.last}\n#{File.read(out)}\n#{File.read(err)}" if early

    Process.kill(signal, pid)
    status = Process.wait2(pid).last
    ended = status.signaled? ? Signal.signame(status.termsig) : status.exitstatus
    Result.new(File.read(out), File.read(err), ended)
  end

  def workers(pool) = { 'FAST_RSPEC_WORKERS' => '3', 'FAST_RSPEC_POOL' => pool }

  # Four groups; `i` is the number of the group.
  def groups(body) = "4.times { |i| RSpec.describe(\"g\#{i}\") { #{body} } }"
end
