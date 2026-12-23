# frozen_string_literal: true

require 'test_helper'
require 'fileutils'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# `fast_rspec` as a program: in which process a suite runs, and what is left of the command there.
class CommandProcessTest < Minitest::Test
  EXE = File.expand_path('../../exe', __dir__)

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

  # By an editor or a CI system that knows of no other process. RSpec finishes the example that is running.
  { 'TERM' => 'SIGTERM', 'INT' => 130 }.each do |signal, ending|
    define_method(:"test_two_suites_are_told_of_a_sig#{signal.downcase}") do
      skip unless Process.respond_to?(:fork)

      spec = <<~RUBY
        RSpec.configure { |c| c.after(:suite) { File.write('cleaned', '') } }
        2.times { |i| RSpec.describe(i.to_s) { it('a') { File.write("up\#{i}", ''); sleep 0.5 } } }
      RUBY
      in_project('spec/a_spec.rb' => spec, 'test/a_test.rb' => "File.write('second', '')") do
        assert_equal ending, interrupted(signal)
        assert_equal %w[cleaned up0], Dir['{cleaned,second,up*}']
      end
    end
  end

  # It would run the other suite, too.
  def test_a_failure_is_not_repeated_with_the_command
    in_project('spec/a_spec.rb' => SPEC, 'test/a_test.rb' => TEST, 'test/b_test.rb' => TEST.sub('ATest', 'BTest')) do
      out, = command('-n', '2', 'FAIL' => '1')
      again = out[/^Reproduce: (.*)/, 1]

      assert_includes again, "-Ilib -Itest #{EXE}/minitest"
      refute_includes again, 'exe/fast_rspec'
    end
  end

  def test_coverage_is_named_after_the_suite
    in_project('test/a_test.rb' => TEST) do
      assert_includes command('FAST_RSPEC_COVERAGE' => '1').first, 'Coverage report generated for Minitest to'
    end
  end

  private

  # The exit status, or the name of the signal, of a command without a terminal that gets it once a test runs.
  def interrupted(signal)
    command = Process.fork do
      Process.setsid
      exec({ 'FAST_RSPEC_WORKERS' => '1' }, RbConfig.ruby, "#{EXE}/fast_rspec", %i[out err] => 'out')
    end
    sleep 0.02 until File.exist?('up0') || Process.wait(command, Process::WNOHANG)
    Process.kill(signal, command)
    status = Process.wait2(command).last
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
