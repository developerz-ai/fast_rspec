# frozen_string_literal: true

require 'test_helper'
require 'fileutils'
require 'open3'
require 'tmpdir'

class DevScriptFixtureTest < Minitest::Test
  private

  def executable(name)
    ENV.fetch('PATH').split(File::PATH_SEPARATOR).map { |dir| File.join(dir, name) }
       .find { |path| File.file?(path) && File.executable?(path) } || raise("missing #{name}")
  end

  def stub(directory, name, body)
    path = File.join(directory, name)
    # A stub firing outside APP_DIR means a dev script lost its cd — exit 99, loudly.
    File.write(path, "#!/usr/bin/env bash\nset -eu\n[ \"$PWD\" = \"$APP_DIR\" ] || exit 99\n#{body}\n")
    File.chmod(0o755, path)
  end

  def command_stubs(directory, label)
    stub(directory, 'bundle', <<~BASH)
      echo "#{label} bundle $*" >> "$SCRIPT_LOG"
      if [ "$*" = "$FAIL_COMMAND" ]; then exit 37; fi
    BASH
    stub(directory, 'gem', %(echo "#{label} gem $*" >> "$SCRIPT_LOG"))
    # Asked for a setting it has none; giving it one works.
    stub(directory, 'git', %(echo "#{label} git $*" >> "$SCRIPT_LOG"; [ $# -gt 2 ]))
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
    FileUtils.mkdir_p([File.join(root, 'bin'), File.join(root, 'apps/fast-rspec'),
                       File.join(root, 'system'), File.join(root, 'selected')])
    [File.join(root, 'system'), File.join(root, 'selected')]
  end

  def copy_scripts(root)
    FileUtils.mkdir_p("#{root}/bin/support")
    %w[setup dev stop rake test support/env.sh].each do |name|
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
    with_fixture do
      @environment['CI'] = nil

      assert_includes run_script('setup').last, "system bundle config set --local path #{@root}/tmp/bundle/lib"
    end
  end

  def test_a_developers_clone_gets_the_pre_commit_hook
    with_fixture do
      @environment['CI'] = nil

      assert_equal ['system git config core.hooksPath', 'system git config core.hooksPath .githooks'],
                   run_script('setup').last.last(2)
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
end

class DevAndStopScriptTest < DevScriptFixtureTest
  def test_dev_delegates_to_the_test_task
    with_fixture { assert_equal [0, ['system bundle exec rake test']], run_script('dev') }
  end

  def test_dev_propagates_test_failure
    with_fixture(failure: 'exec rake test') do
      assert_equal [37, ['system bundle exec rake test']], run_script('dev')
    end
  end

  def test_stop_is_an_idempotent_no_op
    with_fixture do
      2.times { assert_equal [0, []], run_script('stop') }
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
