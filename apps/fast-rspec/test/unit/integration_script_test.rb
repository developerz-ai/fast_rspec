# frozen_string_literal: true

require 'test_helper'
require 'fileutils'
require 'open3'
require 'tmpdir'
require_relative 'support/script_files'

# bin/integration with a stand-in for Docker: which servers each suite gets, and that none stays behind.
class IntegrationScriptTest < Minitest::Test
  include ScriptFiles

  parallelize_me!

  BIN = File.expand_path('../../../../bin', __dir__).freeze
  SUITES = 'apps/fast-rspec/test/integration'
  DOCKER = <<~'SH'
    case "$1" in
      info) [ -z "$NO_DOCKER" ] ;;
      run) echo "start $(echo "$*" | sed 's/.*--name fast_rspec-[0-9]*-\([^ ]*\) .*/\1/')" >> "$LOG" ;;
      port) case "$2" in *-redis-4) echo 127.0.0.1:4 ;; *-postgres-?) echo "127.0.0.1:10${2##*-}" ;; *) echo 127.0.0.1:5 ;; esac ;;
      ps) echo "$*" | grep -q 'label=fast_rspec.integration=.*:[0-9]' && printf 'a1\nb2\n' ;;
      rm) echo "remove $3 $4" >> "$LOG" ;;
    esac
  SH
  STARTED = %w[dragonfly mariadb memcached mysql-1 mysql-2 mysql-3 postgres-1 postgres-2 postgres-3 redis redis-4
               redis-old]
            .map { |name| "start #{name}" }.freeze
  REMOVED = 'remove a1 b2'

  def test_the_servers_start_and_go
    lines, output, status = integration

    assert_equal 0, status.exitstatus, output
    assert_equal [*STARTED, REMOVED].sort, lines.grep(/^(start|remove)/).sort
  end

  def test_every_suite_runs_with_servers_of_its_own
    lines, output, = integration

    assert_equal ['isolation   outside_test.rb', # on MariaDB
                  'isolation 4 ~> 4.8 redis_test.rb', 'isolation 5  redis_test.rb cache_test.rb',
                  'part 1/3 on 101 clones_test.rb', 'part 2/3 on 102 clones_test.rb', 'part 3/3 on 103 clones_test.rb',
                  'rails ~> 7.2.0', 'rails ~> 8.1.0'],
                 lines.grep(/^(isolation|part|rails)/).sort
    assert_includes output, '✓ all green'
  end

  def test_the_servers_go_when_a_suite_fails
    lines, output, status = integration('databases', 'FAIL' => 'clones_test.rb')

    assert_equal [1, REMOVED], [status.exitstatus, lines.last]
    assert_includes output, '✗ failed: sql-1 sql-2 sql-3'
    assert_includes output, "  again: bin/integration databases\n"
  end

  def test_files_go_to_the_suite_named_with_its_servers_alone
    { 'databases' => %w[mysql-1 postgres-1],
      'redis' => %w[dragonfly memcached redis redis-4 redis-old] }.each do |suite, servers|
      lines, = integration(suite, '--', 'test/integration/isolation/clones_test.rb')

      assert_equal(servers.map { |server| "start #{server}" }, lines.grep(/^start/).sort)
      assert_equal 1, lines.grep(/^isolation .* clones_test.rb$/).size
    end
  end

  def test_rails_needs_no_docker_and_databases_say_that_they_do
    assert_equal 0, integration('rails-8.1', 'NO_DOCKER' => '1').last.exitstatus
    lines, output, status = integration('databases', 'NO_DOCKER' => '1')

    assert_equal [[], 75], [lines, status.exitstatus]
    assert_includes output, 'databases needs a running Docker'
  end

  def test_an_unknown_suite_is_a_usage_error
    _lines, output, status = integration('database')

    assert_equal 64, status.exitstatus
    assert_includes output, '  bin/integration redis '
  end

  private

  def integration(*arguments, **env)
    Dir.mktmpdir('integration-script-') do |root|
      fixture(root)
      log = File.join(root, 'log')
      env = { 'PATH' => "#{root}/stubs:/usr/bin:/bin", 'HOME' => root, 'TMPDIR' => root, 'LOG' => log,
              'NO_DOCKER' => '', 'FAIL' => 'nothing', 'FAST_RSPEC_DEV_LIMITS' => 'off', **env }
      output, status = Open3.capture2e(env, 'bash', "#{root}/bin/integration", *arguments, chdir: root,
                                                                                           unsetenv_others: true)
      [File.exist?(log) ? File.readlines(log, chomp: true) : [], output, status]
    end
  end

  def fixture(root)
    directories = %W[bin/support stubs tmp/bundle/lib #{SUITES}/isolation #{SUITES}/rails]
    FileUtils.mkdir_p(directories.map { |dir| File.join(root, dir) })
    FileUtils.cp(File.join(BIN, 'integration'), File.join(root, 'bin'))
    FileUtils.cp(Dir[File.join(BIN, 'support/*.sh')], File.join(root, 'bin/support'))
    %w[clones redis cache].each { |name| File.write("#{root}/#{SUITES}/isolation/#{name}_test.rb", '') }
    script(root, 'stubs/docker', DOCKER)
    script(root, "#{SUITES}/rails/run", 'echo "rails $RAILS_VERSION" >> "$LOG"')
    script(root, "#{SUITES}/isolation/run", <<~SH)
      files=$(for file; do basename "$file"; done | paste -sd' ' -)
      case "$FAST_RSPEC_PARTITION" in
        "") echo "isolation ${FAST_RSPEC_TEST_REDIS_URL##*:} ${REDIS_VERSION:-} $files" >> "$LOG" ;;
        *) echo "part $FAST_RSPEC_PARTITION on ${FAST_RSPEC_TEST_POSTGRES_URL##*:} $files" >> "$LOG" ;;
      esac
      [ "$files" != "$FAIL" ]
    SH
  end

  def script(root, name, body) = write_script(File.join(root, name), "#!/bin/sh\n#{body}")
end
