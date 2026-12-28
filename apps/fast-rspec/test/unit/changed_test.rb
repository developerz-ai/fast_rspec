# frozen_string_literal: true

require 'test_helper'
require 'fileutils'
require 'json'
require 'open3'
require 'tmpdir'

# bin/changed decides which checks a change skips, so a wrong answer here is a silent hole in CI.
class ChangedTest < Minitest::Test
  parallelize_me!

  SCRIPT = File.expand_path('../../../../bin/changed', __dir__).freeze
  LIB = 'apps/fast-rspec/lib'
  UNIT = 'apps/fast-rspec/test/unit'
  ON_SERVERS = %w[databases redis].freeze
  SUITES = [*ON_SERVERS, 'rails-8.1', 'rails-7.2'].freeze
  IN_APPS = %w[rails-8.1 rails-7.2].freeze
  # A few of the unit tests, for what a change of something else selects by name.
  TESTS = { 'autoloads' => '', 'version' => '', 'vcr/a' => 'VCR.use_cassette', 'webmock/a' => '', 'faker/a' => 'Faker',
            'rspec_core/threads' => "require 'webmock/rspec'\nrequire_relative '../runner/support/pools'",
            'runner/a' => '', 'check' => '# bin/check on stand-ins', 'ci' => "File.read('.github/workflows/ci.yml')",
            'public' => "require_relative '../public/try'" }
          .transform_keys { |name| "#{UNIT}/#{name}_test.rb" }.freeze
  FOR_ANY_TEST = ["#{LIB}/fast_rspec/runner/wire.rb", "#{LIB}/fast_rspec/batteries/webmock/wiring.rb",
                  "#{LIB}/fast_rspec/batteries/new.rb", 'apps/fast-rspec/test/test_helper.rb',
                  'apps/fast-rspec/Gemfile', 'apps/fast-rspec/.fast_rspec_timings', 'mise.toml'].freeze
  WORKFLOW = '.github/workflows/ci.yml'
  REPOSITORIES = {} # rubocop:disable Style/MutableConstant -- filled by in_repository
  ONE_AT_A_TIME = Mutex.new

  def test_docs_only_change_touches_nothing
    assert_equal areas(code: false), changed('README.md', 'docs/idea/03-runner.md', 'demo/ruby/README.md')
  end

  def test_battery_change_runs_its_own_oracle_and_the_demos
    assert_equal areas(demo: true, oracles: %w[webmock webmock-6]),
                 changed("#{LIB}/fast_rspec/batteries/webmock/stub.rb")
    assert_equal areas(demo: true, oracles: %w[factory_bot]), changed("#{LIB}/compat/factory_bot_rails.rb")
  end

  def test_every_entry_point_of_a_gem_runs_its_oracle
    assert_equal areas(demo: true, integration: ON_SERVERS, oracles: %w[database_cleaner]),
                 changed("#{LIB}/compat/database_cleaner-active_record.rb")
    assert_equal areas(demo: true, oracles: %w[simplecov simplecov-1]),
                 changed("#{LIB}/compat/simplecov_json_formatter.rb")
    assert_equal areas(demo: true, integration: IN_APPS, oracles: %w[rspec-rails]),
                 changed("#{LIB}/compat/rspec-rails.rb")
  end

  def test_unusual_file_names_still_count
    assert_equal 'true', changed("#{LIB}/fast_rspec/caf\u00e9 \"x\".rb").fetch('code')
  end

  def test_shared_engine_change_runs_both_frontends
    assert_equal areas(demo: true, integration: SUITES, command_line: true,
                       oracles: %w[minitest minitest-6 rspec-core]),
                 changed("#{LIB}/fast_rspec/runner/wire.rb")
  end

  def test_rails_changes_run_the_integration_suites_with_an_app
    assert_equal areas(demo: true, integration: IN_APPS, oracles: %w[rspec-rails]),
                 changed("#{LIB}/generators/rspec/model/model_generator.rb")
    assert_equal areas(integration: IN_APPS), changed('apps/fast-rspec/test/integration/rails/run')
  end

  def test_database_changes_run_the_integration_suite_on_servers
    assert_equal areas(demo: true, integration: ON_SERVERS, oracles: %w[database_cleaner]),
                 changed("#{LIB}/fast_rspec/batteries/database_cleaner/redis.rb")
    assert_equal areas(integration: ON_SERVERS), changed('apps/fast-rspec/test/integration/isolation/run')
    assert_equal SUITES, changed("#{LIB}/fast_rspec/isolation/redis/worker.rb").fetch('integration')
  end

  def test_what_starts_the_integration_suites_runs_them
    assert_equal areas(integration: SUITES), changed('bin/integration')
    assert_equal areas(integration: SUITES), changed('bin/support/env.sh')
    assert_equal areas(integration: SUITES, command_line: true), changed('apps/fast-rspec/test/integration/setup.sh')
  end

  def test_what_the_commands_do_is_compared_with_upstream
    assert_equal areas(demo: true, command_line: true), changed('apps/fast-rspec/exe/minitest')
    assert_equal areas(demo: true, command_line: true, oracles: %w[simplecov-1]),
                 changed('apps/fast-rspec/exe/simplecov')
    assert_equal areas(command_line: true), changed('apps/fast-rspec/test/integration/command_line/helper.rb')
  end

  def test_an_oracles_script_runs_the_newer_majors_that_share_it
    assert_equal areas(oracles: %w[webmock webmock-6]), changed('apps/fast-rspec/test/oracles/webmock/run')
    assert_equal areas(oracles: %w[webmock-6]), changed('apps/fast-rspec/test/oracles/webmock-6/.sha')
  end

  def test_support_change_runs_every_rspec_oracle
    assert_equal areas(demo: true, command_line: true, oracles: %w[rspec-core rspec-expectations rspec-mocks]),
                 changed("#{LIB}/fast_rspec/rspec/support/differ.rb")
  end

  def test_unit_test_and_script_changes_skip_demos_and_oracles
    assert_equal areas, changed("#{UNIT}/version_test.rb", 'bin/check', '.github/workflows/canary.yml')
  end

  def test_what_no_suite_loads_runs_the_unit_tests_alone
    assert_equal areas, changed("#{LIB}/fast_rspec/doctor.rb", "#{LIB}/fast_rspec/doctor/bundle.rb")
  end

  def test_packaging_change_runs_the_demos
    assert_equal areas(demo: true), changed('apps/fast-rspec/fast_rspec.gemspec')
    assert_equal areas(demo: true), changed('apps/fast-rspec/Rakefile')
  end

  def test_all_and_workflow_change_run_everything
    every = answers('.', '--all').fetch('oracles')

    assert_equal Dir.children(File.expand_path('../oracles', __dir__)).sort - %w[support], every.sort
    assert_equal areas(demo: true, integration: SUITES, command_line: true, oracles: every),
                 changed(WORKFLOW)
  end

  def test_an_entry_point_beside_its_directory_counts_as_much
    assert_equal areas(demo: true, oracles: %w[webmock webmock-6]), changed("#{LIB}/fast_rspec/batteries/webmock.rb")
    assert_equal areas(demo: true, command_line: true, oracles: %w[rspec-core]),
                 changed("#{LIB}/compat/rspec/autorun.rb")
  end

  # A machine takes longer to set up than they do. The others take a minute, or need a server or a library.
  def test_the_short_oracles_share_a_machine
    short, *others = jobs(output_of('.', '--all'))

    assert_equal({ 'suite' => 'database_cleaner factory_bot faker minitest minitest-6 rspec-core rspec-expectations ' \
                              'rspec-mocks rspec-rails simplecov', 'cache' => 'short' }, short)
    assert_equal(%w[simplecov-1 simplecov-1 vcr webmock webmock-6], others.map { |job| job['suite'] })
    assert(others.all? { |job| job['cache'] == job['suite'] })
  end

  # A part without a line in .floor, or a line without a part, is a share of the suite that nobody checks.
  def test_the_parts_of_a_suite_are_those_its_floor_has_lines_for
    parts = Hash.new { |hash, suite| hash[suite] = [] }
    jobs(output_of('.', '--all')).each { |job| job['suite'].split.each { |suite| parts[suite] << job['part'] } }

    assert_equal %w[1/2 2/2], parts['simplecov-1']
    parts.each do |suite, given|
      size = File.readlines(File.expand_path("../oracles/#{suite}/.floor", __dir__)).size

      assert_equal size == 1 ? [nil] : (1..size).map { |number| "#{number}/#{size}" }, given, suite
    end
  end

  def test_every_ruby_runs_all_unit_tests_but_for_a_pull_request
    rubies = jobs(output_of('.', '--all'), 'units').group_by { |job| job['ruby'] }

    assert_equal %w[3.2 3.3 3.4 4.0 jruby truffleruby], rubies.keys
    rubies.each do |ruby, given|
      parts = given.size == 1 ? [nil] : (1..given.size).map { |number| "#{number}/#{given.size}" }

      assert_equal parts, given.map { |job| job['part'] }, ruby
    end
    # Those in between are for a release and the canary.
    assert_equal rubies.except('3.3', '3.4').values.flatten,
                 units_for("#{LIB}/fast_rspec/batteries/webmock/stub.rb", option: nil)
  end

  def test_the_slower_rubies_run_what_names_the_change_of_a_pull_request
    { 'fast_rspec/batteries/webmock/stub.rb' => %w[autoloads rspec_core/threads vcr/a webmock/a],
      'compat/vcr.rb' => %w[autoloads vcr/a], 'fast_rspec/batteries/faker/char.rb' => %w[autoloads faker/a] }
      .each { |path, tests| assert_equal tests, slower("#{LIB}/#{path}"), path }
  end

  def test_the_slower_rubies_run_the_tests_that_changed_and_none_for_our_scripts
    assert_equal %w[autoloads vcr/a version], slower("#{LIB}/compat/vcr.rb", "#{UNIT}/version_test.rb")
    [%w[--pull-request], nil].each do |option|
      assert_equal :none, slower('bin/stop', 'apps/fast-rspec/test/public/try.rb', '.github/workflows/canary.yml',
                                 'apps/fast-rspec/test/integration/rails/run', 'README.md', option: option)
    end
  end

  def test_what_the_tests_of_a_directory_share_runs_them_and_those_that_load_it
    assert_equal %w[rspec_core/threads runner/a], slower("#{UNIT}/runner/support/pools.rb")
    assert_equal %w[runner/a], slower("#{UNIT}/runner/a_test.rb")
  end

  def test_the_slower_rubies_run_all_for_what_any_test_may_use
    [*FOR_ANY_TEST, WORKFLOW].each { |path| assert_equal :all, slower(path, "#{UNIT}/version_test.rb"), path }
  end

  # What `bin/check fast` runs. There the tests of our scripts count as well.
  def test_the_inner_loop_runs_the_unit_tests_that_name_the_change
    { "#{LIB}/compat/vcr.rb" => %w[autoloads vcr/a], 'bin/check' => %w[check], WORKFLOW => %w[ci],
      "#{UNIT}/new_test.rb" => %w[new], 'bin/stop' => [], 'README.md' => [],
      'apps/fast-rspec/test/public/try.rb' => %w[public], '.github/workflows/release.yml' => %w[ci] }
      .each { |path, tests| assert_equal tests.map { |name| "test/unit/#{name}_test.rb" }, inner_loop(path), path }
    FOR_ANY_TEST.each { |path| assert_equal %w[all], inner_loop(path), path }
  end

  def test_the_pull_request_of_a_release_and_main_leave_the_rest_to_the_release
    answer, on_main = [%w[--pull-request], []].map { |mode| release(mode) { |file| file.sub('1.0.2', '1.1.0') } }

    assert_equal([areas] * 2, [answer, on_main].map { |given| given.except('units') })
    assert_equal %w[test/unit/version_test.rb], files_of(answer).uniq
    assert_equal(%w[3.2 4.0], on_main.fetch('units').map { |job| job['ruby'] })
  end

  def test_only_the_number_makes_a_release
    more = [%w[--pull-request], []].map do |mode|
      release(mode) { |file| file.sub('1.0.2', '1.1.0').sub('end', "  RELEASED = true\nend") }
    end

    assert_equal([SUITES] * 2, more.map { |answer| answer.fetch('integration') })
    assert_empty(more.flat_map { |answer| files_of(answer) })
  end

  def test_a_file_renamed_out_of_the_gem_still_counts
    in_repository do |root|
      write(root, "#{LIB}/old.rb", "content\n" * 20)
      commit(root)
      FileUtils.mkdir_p(File.join(root, 'attic'))
      git(root, 'mv', "#{LIB}/old.rb", 'attic/old.txt')

      assert_equal 'true', answers(root, 'HEAD').fetch('code')
    end
  end

  private

  def areas(code: true, demo: false, integration: [], command_line: false, oracles: [])
    { 'code' => code.to_s, 'demo' => demo.to_s, 'integration' => integration,
      'command_line' => command_line.to_s, 'oracles' => oracles }
  end

  def changed(*) = answer_for(*).except('units')

  def units_for(*, option: '--pull-request') = answer_for(*, option: option).fetch('units')

  def inner_loop(path)
    in_repository(TESTS) do |root|
      write(root, path, 'changed')
      run_script(root, '--unit-tests', 'HEAD').split
    end
  end

  # What JRuby and TruffleRuby run for a pull request with these files.
  def slower(*paths, option: '--pull-request')
    faster, slower = units_for(*paths, option: option).partition { |job| job['ruby'].match?(/\d/) }

    assert_equal [{ 'ruby' => '3.2' }, { 'ruby' => '4.0' }], faster
    return :none if slower.empty?

    assert_equal(%w[jruby truffleruby], slower.map { |job| job['ruby'] }.uniq)
    tests = slower.map { |job| job['files'].to_s.split }.uniq
    tests == [[]] ? :all : tests.first.map { |file| file[%r{\Atest/unit/(.*)_test\.rb\z}, 1] }
  end

  def files_of(answer) = answer.fetch('units').flat_map { |job| job['files'].to_s.split }

  # With another version.rb than in the last commit.
  def release(option)
    path = "#{LIB}/fast_rspec/version.rb"
    before = "module FastRspec\n  VERSION = '1.0.2'\nend\n"
    in_repository(path => before) do |root|
      write(root, path, yield(before))
      answers(root, *option, 'HEAD')
    end
  end

  def answer_for(*paths, option: nil)
    in_repository(TESTS) do |root|
      paths.each { |path| write(root, path, "#{TESTS[path]} changed\n") }
      answers(root, *option, 'HEAD')
    end
  end

  # Git makes one with the same files only once, as each of its commands is a process. The next ones are copies.
  def in_repository(files = {})
    Dir.mktmpdir('changed-test-') do |root|
      repository = ONE_AT_A_TIME.synchronize { REPOSITORIES[files] ||= new_repository(files) }
      repository.each { |path, content| write(root, path, content) }
      yield root
    end
  end

  def new_repository(files)
    Dir.mktmpdir('changed-test-') do |root|
      git(root, 'init', '--quiet', '--template=')
      files.each { |path, content| write(root, path, content) }
      commit(root)
      Dir.glob('**/*', File::FNM_DOTMATCH, base: root).select { |path| File.file?("#{root}/#{path}") }
         .to_h { |path| [path, File.binread("#{root}/#{path}")] }
    end
  end

  def write(root, path, content)
    FileUtils.mkdir_p(File.dirname(File.join(root, path)))
    File.binwrite(File.join(root, path), content)
  end

  def commit(root)
    git(root, 'add', '.')
    git(root, '-c', 'user.name=t', '-c', 'user.email=t@example.com', 'commit', '--quiet', '--allow-empty', '-m', 'base')
  end

  # With the names of the suites in place of their jobs.
  def answers(root, *)
    answer = output_of(root, *)
    answer.merge('oracles' => jobs(answer).flat_map { |job| job['suite'].split }.uniq,
                 'units' => jobs(answer, 'units'), 'integration' => jobs(answer, 'integration'))
  end

  def jobs(answer, key = 'oracles') = JSON.parse(answer.fetch(key))

  def output_of(...) = run_script(...).lines(chomp: true).to_h { |line| line.split('=', 2) }

  # The script works on the repository it sits in, so the fixture gets its own copy.
  def run_script(root, *)
    script = root == '.' ? SCRIPT : File.join(root, '.git', 'changed').tap { |copy| FileUtils.cp(SCRIPT, copy) }
    output, status = Open3.capture2e('bash', script, *)

    assert_predicate status, :success?, output
    output
  end

  def git(root, *) = system('git', '-C', root, *, exception: true)
end
