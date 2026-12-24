# frozen_string_literal: true

require 'test_helper'
require 'fileutils'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# `fast_rspec` as a program: in which process a suite runs, and what is left of the command there.
class CommandProcessTest < Minitest::Test
  EXE = File.expand_path('../../exe', __dir__)
  COMMAND = [RbConfig.ruby, "#{EXE}/fast_rspec", { %i[out err] => 'out' }].freeze

  SPEC = <<~'RUBY'
    RSpec.describe('a') do
      it('b') { puts "spec in #{Process.pid}: #{File.basename($PROGRAM_NAME)} #{ARGV}" }
    end
  RUBY
  TEST = <<~'RUBY'
    class ATest < Minitest::Test
      def test_a
        path = %w[lib test].all? { |name| $LOAD_PATH.include?(File.expand_path(name)) }
        puts "test in #{Process.pid}: #{File.basename($PROGRAM_NAME)} #{path}"
        flunk if ENV['FAIL']
      end
    end
  RUBY

  # Its examples wait for a SIGINT, and then for another one.
  PATIENT = <<~'RUBY'
    RSpec.configure { |c| c.after(:suite) { File.write('cleaned', '') } }
    2.times do |i|
      RSpec.describe(i.to_s) do
        it('a') do
          File.write("up#{i}", '')
          500.times { RSpec.world.wants_to_quit ? break : sleep(0.02) }
          sleep 0.3
        end
      end
    end
  RUBY

  # Another process would load Ruby and the bundle a second time.
  def test_a_suite_runs_in_the_process_of_the_command
    in_project('spec/a_spec.rb' => SPEC) do
      out, status = command('--seed', '1', 'spec/a_spec.rb')

      assert_includes out, %(spec in #{status.pid}: rspec ["--seed", "1", "spec/a_spec.rb"])
    end
    in_project('test/a_test.rb' => TEST) do
      out, status = command

      assert_includes out, "test in #{status.pid}: minitest true"
    end
  end

  def test_rails_runs_its_own_tests
    rails = "puts \"rails \#{ARGV} \#{Process.pid} \#{File.basename($0)}\"\nexit 3 if $0 == __FILE__\n"
    in_project('bin/rails' => rails, 'test/a_test.rb' => '') do
      out, status = command('test/a_test.rb')

      assert_equal [3, %(rails ["test", "test/a_test.rb"] #{status.pid} rails\n)], [status.exitstatus, out]
    end
  end

  def test_two_suites_do_not_share_a_process_and_either_can_fail_the_run
    in_project('spec/a_spec.rb' => SPEC, 'test/a_test.rb' => TEST) do
      out, status = command
      processes = out.scan(/(?:spec|test) in (\d+)/).flatten

      assert_equal 0, status.exitstatus
      assert_equal 2, (processes - [status.pid.to_s]).uniq.size
      assert_equal 1, command('FAIL' => '1').last.exitstatus
    end
  end

  # By an editor or a CI system that knows of no other process, or all of them at once, by Ctrl-C or `timeout`.
  # RSpec finishes the example that is running. A second SIGINT would end it at once.
  { 'a_sigterm' => ['TERM', 1, false], 'a_sigint' => ['INT', 1, false], 'a_sigint_in_a_terminal' => ['INT', 1, true],
    'a_sigint_for_the_group' => ['INT', -1, false], 'ctrl_c' => ['INT', -1, true] }.each do |name, how|
    define_method(:"test_two_suites_are_told_of_#{name}") do
      skip unless Process.respond_to?(:fork)

      in_project('spec/a_spec.rb' => PATIENT, 'test/a_test.rb' => "File.write('second', '')") do
        assert_equal how.first == 'INT' ? 130 : 'SIGTERM', interrupted(*how)
        assert_equal %w[cleaned up0], Dir['{cleaned,second,up*}']
      end
    end
  end

  # The suite is being started, which can take a while on a busy machine, and does not listen yet.
  def test_two_suites_are_told_of_a_signal_that_comes_early
    skip unless Process.respond_to?(:fork)

    early = <<~RUBY
      Process.singleton_class.prepend(Module.new do
        def fork = super { sleep(0.5) && yield }.tap { sleep(0.1) && Process.kill('TERM', Process.pid) }
      end)
    RUBY
    spec = "File.write('ran', '')\nRSpec.describe('a') { it('b') {} }"
    in_project('spec/a_spec.rb' => spec, 'test/a_test.rb' => "File.write('ran', '')", 'early.rb' => early) do
      status = wait_for(start('RUBYOPT' => "-r#{Dir.pwd}/early"))

      assert_equal ['SIGTERM', false], [status, File.exist?('ran')]
    end
  end

  # It would run the other suite, too.
  def test_a_failure_is_not_repeated_with_the_command
    skip 'threads run these classes one after the other, so there is no command' unless Process.respond_to?(:fork)

    in_project('spec/a_spec.rb' => SPEC, 'test/a_test.rb' => TEST, 'test/b_test.rb' => TEST.sub('ATest', 'BTest')) do
      out, = command('-n', '2', 'FAIL' => '1', 'FAST_RSPEC_CONFIRM' => '0')
      again = out[/^Reproduce: (.*)/, 1]

      assert_includes again, "-Ilib -Itest #{EXE}/minitest"
      refute_includes again, 'exe/fast_rspec'
    end
  end

  # Our simplecov asks which framework runs, and the command has loaded neither by then.
  def test_coverage_is_named_after_the_suite
    in_project('test/a_test.rb' => TEST) do
      assert_includes command('FAST_RSPEC_COVERAGE' => '1').first, 'Coverage report generated for Minitest to'
    end
  end

  private

  # How a command ends that gets the signal once a test runs, by itself or, if `whom` is -1, with its group.
  def interrupted(signal, whom, terminal)
    *ends, command = terminal ? start_in_terminal : start
    sleep 0.02 until File.exist?('up0') || Process.wait(command, Process::WNOHANG)
    Process.kill(signal, whom * command)
    wait_for(command)
  ensure
    ends&.each(&:close)
  end

  # Without a terminal, and as the first process of a group.
  def start(env = {})
    Process.fork do
      Process.setsid
      exec({ 'FAST_RSPEC_WORKERS' => '1', **env }, *COMMAND)
    end
  end

  # The two ends of the terminal and the process, which is the first of a group here, too.
  def start_in_terminal
    require 'pty' # which TruffleRuby does not have
    PTY.spawn({ 'FAST_RSPEC_WORKERS' => '1' }, *COMMAND)
  end

  # The exit status, or the name of the signal, once all of the group are gone.
  def wait_for(command)
    status = Process.wait2(command).last
    200.times { Process.kill(0, -command) && sleep(0.05) }

    flunk 'the suite goes on'
  rescue Errno::ESRCH
    status.signaled? ? "SIG#{Signal.signame(status.termsig)}" : status.exitstatus
  end

  def command(*, **env)
    # The worker that this test runs in has a number, and coverage is reported by the first one only.
    env = { 'FAST_RSPEC_WORKERS' => nil, 'SEED' => nil, 'FAST_RSPEC_COVERAGE' => nil, 'FAIL' => nil,
            'TEST_ENV_NUMBER' => nil, **env }
    Open3.capture2e(env, RbConfig.ruby, "#{EXE}/fast_rspec", *)
  end

  def in_project(files, &)
    Dir.mktmpdir do |directory|
      files.each do |name, content|
        path = File.join(directory, name)
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, content)
      end
      Dir.chdir(File.realpath(directory), &)
    end
  end
end
