# frozen_string_literal: true

require 'test_helper'
require 'fileutils'
require 'json'
require 'open3'
require 'tmpdir'

# bin/changed decides which checks a change skips, so a wrong answer here is a silent hole in CI.
class ChangedTest < Minitest::Test
  SCRIPT = File.expand_path('../../../../bin/changed', __dir__).freeze
  LIB = 'apps/fast-rspec/lib'

  def test_docs_only_change_touches_nothing
    assert_equal areas(code: false), changed('README.md', 'docs/idea/03-runner.md', 'demo/ruby/README.md')
  end

  def test_battery_change_runs_its_own_oracle_and_the_demos
    assert_equal areas(demo: true, oracles: %w[webmock webmock-6]),
                 changed("#{LIB}/fast_rspec/batteries/webmock/stub.rb")
    assert_equal areas(demo: true, oracles: %w[factory_bot]), changed("#{LIB}/compat/factory_bot_rails.rb")
  end

  def test_every_entry_point_of_a_gem_runs_its_oracle
    assert_equal areas(demo: true, integration: true, oracles: %w[database_cleaner]),
                 changed("#{LIB}/compat/database_cleaner-active_record.rb")
    assert_equal areas(demo: true, oracles: %w[simplecov simplecov-1]),
                 changed("#{LIB}/compat/simplecov_json_formatter.rb")
    assert_equal areas(demo: true, integration: true, oracles: %w[rspec-rails]),
                 changed("#{LIB}/compat/rspec-rails.rb")
  end

  def test_unusual_file_names_still_count
    assert_equal 'true', changed("#{LIB}/fast_rspec/caf\u00e9 \"x\".rb").fetch('code')
  end

  def test_shared_engine_change_runs_both_frontends
    assert_equal areas(demo: true, integration: true, command_line: true, oracles: %w[minitest minitest-6 rspec-core]),
                 changed("#{LIB}/fast_rspec/runner/wire.rb")
  end

  def test_rails_and_database_changes_run_the_integration_suites
    assert_equal areas(demo: true, integration: true, oracles: %w[rspec-rails]),
                 changed("#{LIB}/generators/rspec/model/model_generator.rb")
    assert_equal areas(integration: true), changed('apps/fast-rspec/test/integration/rails/run')
    assert_equal areas(demo: true, integration: true, oracles: %w[database_cleaner]),
                 changed("#{LIB}/fast_rspec/batteries/database_cleaner/redis.rb")
  end

  def test_what_starts_the_integration_suites_runs_them
    assert_equal areas(integration: true), changed('bin/integration')
    assert_equal areas(integration: true), changed('bin/support/env.sh')
    assert_equal areas(integration: true, command_line: true), changed('apps/fast-rspec/test/integration/setup.sh')
  end

  def test_what_the_commands_do_is_compared_with_upstream
    assert_equal areas(demo: true, command_line: true), changed('apps/fast-rspec/exe/minitest')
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
    assert_equal areas, changed('apps/fast-rspec/test/unit/version_test.rb', 'bin/check')
  end

  def test_packaging_change_runs_the_demos
    assert_equal areas(demo: true), changed('apps/fast-rspec/fast_rspec.gemspec')
    assert_equal areas(demo: true), changed('apps/fast-rspec/Rakefile')
  end

  def test_all_and_workflow_change_run_everything
    every = run_script('.', '--all').fetch('oracles')

    assert_equal Dir.children(File.expand_path('../oracles', __dir__)).sort - %w[support], every.sort
    assert_equal areas(demo: true, integration: true, command_line: true, oracles: every),
                 changed('.github/workflows/ci.yml')
  end

  def test_an_entry_point_beside_its_directory_counts_as_much
    assert_equal areas(demo: true, oracles: %w[webmock webmock-6]), changed("#{LIB}/fast_rspec/batteries/webmock.rb")
    assert_equal areas(demo: true, command_line: true, oracles: %w[rspec-core]),
                 changed("#{LIB}/compat/rspec/autorun.rb")
  end

  # A part without a line in .floor, or a line without a part, is a share of the suite that nobody checks.
  def test_the_parts_of_a_suite_are_those_its_floor_has_lines_for
    parts = jobs(output_of('.', '--all')).group_by { |job| job['suite'] }
    parts.transform_values! { |of_suite| of_suite.map { |job| job['part'] } }

    assert_equal %w[1/2 2/2], parts['simplecov-1']
    parts.each do |suite, given|
      size = File.readlines(File.expand_path("../oracles/#{suite}/.floor", __dir__)).size

      assert_equal size == 1 ? [nil] : (1..size).map { |number| "#{number}/#{size}" }, given, suite
    end
  end

  def test_a_file_renamed_out_of_the_gem_still_counts
    in_repository do |root|
      write(root, "#{LIB}/old.rb", "content\n" * 20)
      commit(root)
      FileUtils.mkdir_p(File.join(root, 'attic'))
      git(root, 'mv', "#{LIB}/old.rb", 'attic/old.txt')

      assert_equal 'true', run_script(root, 'HEAD').fetch('code')
    end
  end

  private

  def areas(code: true, demo: false, integration: false, command_line: false, oracles: [])
    { 'code' => code.to_s, 'demo' => demo.to_s, 'integration' => integration.to_s,
      'command_line' => command_line.to_s, 'oracles' => oracles }
  end

  def changed(*paths)
    in_repository do |root|
      paths.each { |path| write(root, path, "changed\n") }
      run_script(root, 'HEAD')
    end
  end

  def in_repository
    Dir.mktmpdir('changed-test-') do |root|
      git(root, 'init', '--quiet')
      commit(root)
      yield root
    end
  end

  def write(root, path, content)
    FileUtils.mkdir_p(File.dirname(File.join(root, path)))
    File.write(File.join(root, path), content)
  end

  def commit(root)
    git(root, 'add', '.')
    git(root, '-c', 'user.name=t', '-c', 'user.email=t@example.com', 'commit', '--quiet', '--allow-empty', '-m', 'base')
  end

  # With the names of the suites in place of their jobs.
  def run_script(root, *)
    answer = output_of(root, *)
    answer.merge('oracles' => jobs(answer).map { |job| job['suite'] }.uniq)
  end

  def jobs(answer) = JSON.parse(answer.fetch('oracles'))

  # The script works on the repository it sits in, so the fixture gets its own copy.
  def output_of(root, *)
    script = root == '.' ? SCRIPT : File.join(root, '.git', 'changed').tap { |copy| FileUtils.cp(SCRIPT, copy) }
    output, status = Open3.capture2e('bash', script, *)

    assert_predicate status, :success?, output
    output.lines(chomp: true).to_h { |line| line.split('=', 2) }
  end

  def git(root, *) = system('git', '-C', root, *, exception: true)
end
