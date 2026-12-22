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
    stub(directory, 'ruby', <<~BASH)
      echo "#{label} ruby" >> "$SCRIPT_LOG"
      printf '%s' "$TEST_ENGINE"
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
    FileUtils.mkdir_p([File.join(root, 'bin'), File.join(root, 'apps/fast-rspec'),
                       File.join(root, 'system'), File.join(root, 'selected')])
    [File.join(root, 'system'), File.join(root, 'selected')]
  end

  def copy_scripts(root)
    FileUtils.mkdir_p("#{root}/bin/support")
    %w[setup dev stop rake gem-smoke support/env.sh].each do |name|
      FileUtils.cp(File.expand_path("../../../../bin/#{name}", __dir__), "#{root}/bin/#{File.dirname(name)}")
    end
  end

  def system_stubs(directory)
    %w[bash dirname date env].each { |name| File.symlink(executable(name), File.join(directory, name)) }
    stub(directory, 'dpkg', 'exit 0')
  end

  def fixture_environment(system_bin, selected_bin)
    @environment = {
      'PATH' => system_bin, 'SELECTED_BIN' => selected_bin,
      'SCRIPT_LOG' => File.join(@root, 'commands.log'),
      'APP_DIR' => File.join(@root, 'apps/fast-rspec'),
      'TEST_ENGINE' => 'ruby', 'FAIL_COMMAND' => '',
      'BASH_ENV' => nil, 'ENV' => nil, 'RBENV_VERSION' => nil, 'BUNDLE_PATH' => nil, 'CI' => '1'
    }
  end

  def with_fixture(mise: false, engine: 'ruby', failure: '')
    Dir.mktmpdir('dev-scripts') do |root|
      prepare_fixture(root, mise)
      @environment['TEST_ENGINE'] = engine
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
      assert_equal [0, ['system bundle install', 'system ruby', 'system bundle exec rake compile']], run_script('setup')
    end
  end

  # The checkout's `rspec` and `minitest` commands must not end up among the machine's gems.
  def test_a_developers_machine_gets_a_bundle_inside_the_repository
    with_fixture do
      @environment['CI'] = nil

      assert_includes run_script('setup').last, "system bundle config set --local path #{@root}/tmp/bundle/lib"
    end
  end

  def test_a_ruby_from_rbenv_is_enough
    with_fixture(mise: true) do
      @environment['RBENV_VERSION'] = '4.0.10'

      assert_equal 'system bundle install', run_script('setup').last.first
    end
  end

  def test_mise_selects_bundle_ruby_and_rake
    with_fixture(mise: true) do
      assert_equal [0, ['mise install', 'mise env --shell bash', 'selected bundle install',
                        'selected ruby', 'selected bundle exec rake compile']], run_script('setup')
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

  def test_bundle_install_failure_stops_before_compilation
    with_fixture(failure: 'install') do
      assert_equal [37, ['system bundle install']], run_script('setup')
    end
  end

  def test_compile_failure_is_propagated
    with_fixture(failure: 'exec rake compile') do
      assert_equal [37, ['system bundle install', 'system ruby', 'system bundle exec rake compile']],
                   run_script('setup')
    end
  end

  def test_alternate_engines_skip_compilation
    %w[jruby truffleruby].each do |engine|
      with_fixture(mise: true, engine: engine) do
        assert_equal [0, ['mise install', 'mise env --shell bash', 'selected bundle install',
                          'selected ruby']], run_script('setup')
      end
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
