# frozen_string_literal: true

require 'test_helper'
require 'fileutils'
require 'open3'
require 'socket'
require 'tmpdir'
require_relative 'support/script_files'

# bin/setup, bin/dev, bin/stop, bin/rake and bin/test, with stand-ins for what they call.
class DevScriptFixtureTest < Minitest::Test
  include ScriptFiles

  def self.inherited(test_class) = super.tap { test_class.parallelize_me! }

  private

  def executable(name)
    ENV.fetch('PATH').split(File::PATH_SEPARATOR).map { |dir| File.join(dir, name) }
       .find { |path| File.file?(path) && File.executable?(path) } || raise("missing #{name}")
  end

  def stub(directory, name, body)
    path = File.join(directory, name)
    # A stub firing outside APP_DIR means a dev script lost its cd — exit 99, loudly.
    write_script(path, "#!/usr/bin/env bash\nset -eu\n[ \"$PWD\" = \"$APP_DIR\" ] || exit 99\n#{body}\n")
  end

  def command_stubs(directory, label)
    stub(directory, 'bundle', <<~BASH)
      echo "#{label} bundle $*" >> "$SCRIPT_LOG"
      if [ "$*" = "$FAIL_COMMAND" ]; then exit 37; fi
    BASH
    stub(directory, 'gem', %(echo "#{label} gem $*" >> "$SCRIPT_LOG"))
  end

  def mise_stub(directory)
    stub(directory, 'mise', <<~'BASH')
      echo "mise $*" >> "$SCRIPT_LOG"
      if [ "mise $*" = "$FAIL_COMMAND" ]; then exit 37; fi
      if [ "$1" = env ]; then printf 'export PATH="%s:$PATH"\n' "$SELECTED_BIN"; fi
    BASH
  end

  def prepare_fixture(root, mise)
    @root = root
    system_bin, selected_bin = mirror_layout(root)
    copy_scripts(root)
    system_stubs(system_bin)
    command_stubs(system_bin, 'system')
    command_stubs(selected_bin, 'selected')
    mise_stub(system_bin) if mise
    fixture_environment(system_bin, selected_bin)
  end

  # The real scripts cd to "$(dirname "$0")/../apps/fast-rspec" — the fixture mirrors that.
  def mirror_layout(root)
    FileUtils.mkdir_p(%w[bin apps/fast-rspec system selected tmp/bundle/lib].map { |dir| File.join(root, dir) })
    File.write("#{root}/apps/fast-rspec/.ruby-version", "4.0\n")
    [File.join(root, 'system'), File.join(root, 'selected')]
  end

  def copy_scripts(root)
    FileUtils.mkdir_p("#{root}/bin/support")
    %w[setup dev stop rake test support/env.sh support/limits.sh].each do |name|
      FileUtils.cp(File.expand_path("../../../../bin/#{name}", __dir__), "#{root}/bin/#{File.dirname(name)}")
    end
  end

  def system_stubs(directory)
    %w[bash dirname find sort].each { |name| File.symlink(executable(name), File.join(directory, name)) }
  end

  def fixture_environment(system_bin, selected_bin)
    @environment = {
      'PATH' => system_bin, 'SELECTED_BIN' => selected_bin,
      'SCRIPT_LOG' => File.join(@root, 'commands.log'),
      'APP_DIR' => File.join(@root, 'apps/fast-rspec'),
      'FAIL_COMMAND' => '',
      'BASH_ENV' => nil, 'ENV' => nil, 'RBENV_VERSION' => nil, 'BUNDLE_PATH' => nil, 'CI' => '1'
    }
  end

  def with_fixture(mise: false, failure: '')
    Dir.mktmpdir('dev-scripts') do |root|
      prepare_fixture(root, mise)
      @environment['FAIL_COMMAND'] = failure
      yield
    end
  end

  def run_script(name, *)
    output, status = Open3.capture2e(
      @environment, File.join(@environment.fetch('PATH'), 'bash'),
      File.join(@root, 'bin', name), *, chdir: @root
    )
    raise Minitest::Assertion, output unless status.exited?

    [status.exitstatus, command_log]
  end

  def command_log
    log = @environment.fetch('SCRIPT_LOG')
    File.exist?(log) ? File.readlines(log, chomp: true) : []
  end
end

class SetupScriptTest < DevScriptFixtureTest
  def test_absent_mise_uses_system_ruby
    with_fixture do
      assert_equal [0, ['system bundle install']], run_script('setup')
    end
  end

  # The checkout's `rspec` and `minitest` commands must not end up among the machine's gems.
  def test_a_developers_machine_gets_a_bundle_inside_the_repository
    with_clone do
      assert_includes run_script('setup').last, "system bundle config set --local path #{@root}/tmp/bundle/lib"
    end
  end

  def test_a_developers_clone_gets_the_pre_commit_hook
    with_clone { assert_equal '.githooks', hooks_path_after_setup }
  end

  # Git looks for all hooks in one place, so ours would switch off a pre-push hook, too.
  def test_a_clone_with_a_hook_of_its_own_keeps_it
    with_clone do
      File.write("#{@root}/.git/hooks/pre-push", '', perm: 0o755)

      assert_equal '', hooks_path_after_setup
    end
  end

  def test_a_clone_that_has_its_hooks_elsewhere_keeps_them
    with_clone do
      git('config', 'core.hooksPath', 'mine')

      assert_equal 'mine', hooks_path_after_setup
    end
  end

  def test_a_ruby_from_rbenv_is_enough
    with_fixture(mise: true) do
      @environment['RBENV_VERSION'] = '4.0.10'

      assert_equal 'system bundle install', run_script('setup').last.first
    end
  end

  def test_mise_selects_the_bundler
    with_fixture(mise: true) do
      assert_equal [0, ['mise install', 'mise env --shell bash', 'selected bundle install']], run_script('setup')
    end
  end

  def test_mise_install_failure_stops_provisioning
    with_fixture(mise: true, failure: 'mise install') do
      assert_equal [37, ['mise install']], run_script('setup')
    end
  end

  def test_mise_environment_failure_stops_provisioning
    with_fixture(mise: true, failure: 'mise env --shell bash') do
      assert_equal [37, ['mise install', 'mise env --shell bash']], run_script('setup')
    end
  end

  def test_bundle_install_failure_is_propagated
    with_fixture(failure: 'install') do
      assert_equal [37, ['system bundle install']], run_script('setup')
    end
  end

  private

  # With Git's own sample hooks, whatever the machine's templates are.
  def with_clone
    with_fixture do
      File.symlink(executable('git'), "#{@environment.fetch('PATH')}/git")
      @environment.update('CI' => nil, 'GIT_CONFIG_GLOBAL' => File::NULL, 'GIT_CONFIG_NOSYSTEM' => '1')
      git('init', '--quiet', '--template=')
      FileUtils.mkdir_p("#{@root}/.git/hooks")
      File.write("#{@root}/.git/hooks/pre-commit.sample", '', perm: 0o755)
      yield
    end
  end

  def git(*) = Open3.capture2e(@environment, 'git', '-C', @root, *).first.chomp

  def hooks_path_after_setup
    assert_equal 0, run_script('setup').first
    git('config', 'core.hooksPath')
  end
end

class DevAndStopScriptTest < DevScriptFixtureTest
  def test_dev_leads_from_a_fresh_clone_to_a_green_suite
    with_fixture { assert_equal [0, ['system bundle install', 'system bundle exec rake test']], run_script('dev') }
  end

  def test_dev_stops_where_something_fails
    { 'install' => 1, 'exec rake test' => 2 }.each do |failure, commands|
      with_fixture(failure: failure) do
        status, log = run_script('dev')

        assert_equal [37, commands], [status, log.size]
      end
    end
  end

  def test_stop_without_docker_has_nothing_to_do
    with_fixture do
      2.times { assert_equal [0, []], run_script('stop') }
    end
  end

  # Both are named after the script that started them. This process is one that is still there. What another
  # host has started on the same Docker cannot be told to be dead.
  def test_stop_clears_up_after_killed_runs_and_no_others
    with_fixture do
      dead = Process.wait2(spawn('true')).first
      host = Socket.gethostname
      list('docker', 'ps', "a1 #{host}:#{dead}", "b2 #{host}:#{Process.pid}", "c3 another-host:#{dead}")
      list('systemctl', '--user list-units', *[Process.pid, dead].map { |script| "fast_rspec-#{script}.scope loaded" })
      status, log = run_script('stop')

      assert_equal 0, status
      assert_equal ["systemctl --user stop fast_rspec-#{dead}.scope", 'docker rm -f a1'], log.grep(/ stop | rm /)
    end
  end

  private

  # A command that answers `query` with these lines.
  def list(name, query, *lines)
    write_script(File.join(@environment.fetch('PATH'), name), <<~BASH)
      #!/usr/bin/env bash
      echo "#{name} $*" >> "$SCRIPT_LOG"
      case "$*" in "#{query}"*) echo "#{lines.join("\n")}" ;; esac
    BASH
  end
end

# bin/support/limits.sh, by way of the scripts that source it.
class LimitsTest < DevScriptFixtureTest
  SCOPE = /\Asystemd-run --user --scope .*OOMPolicy=continue --unit=fast_rspec-\d+ -p MemoryMax=\d+K .*-- \S+rake a b\z/

  # Whoever has a lower one keeps it.
  PRIORITY = [5, Process.getpriority(Process::PRIO_PROCESS, 0)].max

  def setup = (skip 'Linux only' unless File.exist?('/proc/meminfo'))

  def test_a_run_gets_a_scope_with_a_limit_and_a_low_priority
    with_systemd do
      status, (probe, scope, *commands) = run_script('rake', 'a', 'b')

      assert_equal [0, ["set #{PRIORITY} 300 bundle exec rake a b"]], [status, commands]
      assert_match(/ true\z/, probe)
      assert_match SCOPE, scope
    end
  end

  def test_without_a_session_of_systemds_it_runs_all_the_same
    with_systemd do
      @environment['NO_SESSION'] = '1'

      assert_equal "set #{PRIORITY} 300 bundle exec rake a b", run_script('rake', 'a', 'b').last.last
    end
  end

  def test_neither_ci_nor_a_script_called_by_another_starts_a_scope
    [{ 'CI' => 'true' }, { 'FAST_RSPEC_DEV_LIMITS' => 'off' }].each do |env|
      with_systemd do
        @environment.update(env)

        assert_equal 1, run_script('rake', 'a').last.size
      end
    end
  end

  private

  def with_systemd
    with_fixture do
      path = @environment.fetch('PATH')
      @environment.update('CI' => nil, 'FAST_RSPEC_DEV_LIMITS' => nil)
      %w[awk nice renice cat].each { |name| File.symlink(executable(name), File.join(path, name)) }
      stub(path, 'bundle', <<~BASH)
        echo "${FAST_RSPEC_DEV_LIMITS:-none} $(nice) $(cat /proc/self/oom_score_adj) bundle $*" >> "$SCRIPT_LOG"
      BASH
      write_script(File.join(path, 'systemd-run'), <<~BASH)
        #!/usr/bin/env bash
        echo "systemd-run $*" >> "$SCRIPT_LOG"
        while [ "$1" != -- ]; do [ "$1" != true ] || exit "${NO_SESSION:-0}"; shift; done
        shift; exec "$@"
      BASH
      yield
    end
  end
end

class RakeScriptTest < DevScriptFixtureTest
  def test_rake_delegates_from_the_app_dir
    with_fixture { assert_equal [0, ['system bundle exec rake test:oracles']], run_script('rake', 'test:oracles') }
  end
end

class TestScriptTest < DevScriptFixtureTest
  def test_paths_are_taken_from_the_gem_and_from_the_repository
    with_test_files do
      command = 'system bundle exec ruby exe/minitest test/unit/a_test.rb:3 -n . test/unit/b_test.rb'

      assert_equal [0, [command]],
                   run_script('test', 'apps/fast-rspec/test/unit/a_test.rb:3', '-n', '.', 'test/unit/b_test.rb')
    end
  end

  def test_without_a_path_everything_runs
    with_test_files do
      assert_equal [0, ['system bundle exec ruby exe/minitest --seed 1 test/unit/a_test.rb test/unit/b_test.rb']],
                   run_script('test', '--seed', '1')
    end
  end

  # Which `minitest` itself has no option for.
  def test_a_part_is_handed_on_in_the_environment
    with_test_files do
      stub(@environment.fetch('PATH'), 'bundle', 'echo "$FAST_RSPEC_PARTITION: $*" >> "$SCRIPT_LOG"')
      command = '2/5: exec ruby exe/minitest test/unit/a_test.rb'

      assert_equal [0, [command]], run_script('test', '--partition', '2/5', 'test/unit/a_test.rb')
      assert_equal [0, [command] * 2], run_script('test', 'test/unit/a_test.rb', '--partition=2/5')
      assert_equal 64, run_script('test', '--partition').first
    end
  end

  def test_a_mistyped_path_does_not_run_everything
    with_test_files { assert_equal [66, []], run_script('test', 'test/unit/c_test.rb') }
  end

  private

  def with_test_files
    with_fixture do
      directory = File.join(@environment.fetch('APP_DIR'), 'test/unit')
      FileUtils.mkdir_p(directory)
      %w[a_test.rb b_test.rb].each { |name| FileUtils.touch(File.join(directory, name)) }
      yield
    end
  end
end
