# frozen_string_literal: true

require 'test_helper'
require 'fileutils'
require 'tempfile'
require 'tmpdir'
require_relative 'doctor/support/examination'

class DoctorTest < Minitest::Test
  include DoctorExamination

  Bundle = FastRspec::Doctor::Bundle

  def test_a_switched_project_has_nothing_left_to_do
    status, report = examine({ 'spec/a_spec.rb' => '', 'bin/rspec' => 'load Gem.bin_path("fast_rspec", "rspec")' },
                             named: %w[rails fast_rspec shoulda-matchers])

    assert_equal 0, status
    assert_match(%r{^  rspec     spec/, 1 file$}, report)
    assert_equal 'Nothing left to do.', report.lines.last.chomp
  end

  def test_gems_that_are_built_in_are_named_in_the_command_that_removes_them
    status, report = examine({}, named: %w[rails vcr rspec-rails parallel_tests])

    assert_equal 1, status
    assert_includes report, 'bundle remove parallel_tests rspec-rails vcr'
  end

  # Without the line another gem would bring in Minitest 6, and with it that version's behaviour.
  def test_a_line_that_keeps_the_suite_on_minitest_5_stays
    versions = { 'minitest' => Gem::Version.new('5.27.0') }
    required = examine({}, named: %w[minitest vcr], versions: versions)
    kept = examine({}, named: %w[minitest], unrequired: %w[minitest], versions: versions)

    assert_equal [1, 0], [required.first, kept.first]
    assert_match(/bundle remove vcr\n  - add `require: false` to the line with gem 'minitest'\. Do not/, required.last)
    assert_includes kept.last, "gem 'minitest' stays: ours behaves like the version it asks for, 5.27.0"
  end

  # `bundle remove faker` would break the seeds of an environment that has no test gems.
  def test_a_gem_that_the_app_may_use_outside_its_tests_is_not_simply_removed
    bundle = { named: %w[faker vcr], elsewhere: { 'faker' => [:default], 'vcr' => [:default] } }
    asked = examine({}, **bundle)
    kept = examine({}, **bundle, named: %w[faker], unrequired: %w[faker])

    assert_equal [1, 0], [asked.first, kept.first]
    assert_match(/remove vcr\n  - faker is in the group default, which .* add `require: false` to it/, asked.last)
    assert_includes kept.last, "gem 'faker' stays for the group default: tests use ours"
  end

  # `require 'diff/lcs'` worked as long as rspec-expectations was there.
  def test_gems_that_only_the_old_stack_brought_along_are_to_be_named
    files = { 'lib/a.rb' => "require 'diff/lcs/hunk'\n", 'spec/b_spec.rb' => "require 'addressable/uri'\n" }
    needs = { 'fast_rspec' => [], 'rspec' => %w[diff-lcs], 'diff-lcs' => [], 'launchy' => %w[addressable],
              'addressable' => [] }
    before, after = [%w[fast_rspec rspec launchy], %w[fast_rspec launchy]].map do |named|
      examine(files, named: named, needs: needs.slice(*named, 'addressable')).last
    end

    [before, after].each { |report| assert_includes report, "add `gem 'diff-lcs'` to the Gemfile: lib/a.rb requires" }
    refute_includes before + after, "gem 'addressable'"
    refute_includes examine(files, named: %w[fast_rspec diff-lcs launchy], needs: needs).last, "add `gem 'diff-lcs'`"
  end

  def test_a_threshold_set_for_simplecov_0_is_to_be_checked
    files = { '.simplecov' => "SimpleCov.start do\n  minimum_coverage 90\nend\n" }
    old, new = %w[0.22.0 1.3.2].map do |version|
      examine(files, named: %w[simplecov], versions: { 'simplecov' => Gem::Version.new(version) }).last
    end

    assert_includes old, 'check `minimum_coverage` in .simplecov against the first report'
    refute_includes new, 'minimum_coverage'
  end

  def test_expectations_that_minitest_6_dropped_are_counted
    files = { 'test/a_test.rb' => "it('a') { total.must_equal 3 }\n", 'test/b_test.rb' => "path.path_must_exist\n",
              'test/c_test.rb' => "_(x).must_equal 3\nvalue(x).wont_be :nil?\n  expect { x }.must_raise\n" \
                                  "}.must_raise KeyError\n# x.must_equal y\nheaders.must_revalidate\n" }
    report = examine(files).last

    assert_includes report, 'no `x.must_equal y`, which 2 files use (test/a_test.rb).'
    assert_includes report, "`gem 'minitest', '~> 5', require: false`"
    refute_includes examine(files, versions: { 'minitest' => Gem::Version.new('5.27.0') }).last, 'must_equal'
  end

  def test_plugins_that_nobody_loads_under_minitest_6_are_named
    { '' => true, 'Minitest.load_plugins' => false, 'Minitest.load :ci' => false, 'Minitest.load(*PLUGINS)' => false,
      "Minitest.load 'other', 'ci'" => false, 'Minitest.load :other # ci' => true,
      '# Minitest.load_plugins' => true }.each do |line, silent|
      report = with_plugin('minitest-ci', 'module Minitest; end', "require 'minitest/autorun'\n#{line}\n")

      assert_equal silent, report.include?('nothing here does it for minitest-ci: add `Minitest.load_plugins`'), line
    end
  end

  def test_plugins_that_need_no_loading_are_left_out
    helper = "require 'minitest/ci'\n"

    [['minitest-ci', 'Minitest.register_plugin(:ci)'], ['railties', '']].each do |gem, code|
      refute_includes with_plugin(gem, code, helper), 'load_plugins'
    end
  end

  def test_a_minitest_6_line_can_go
    report = examine({}, named: %w[minitest], versions: { 'minitest' => Gem::Version.new('6.1.0') }).last

    assert_includes report, 'bundle remove minitest'
    refute_includes report, 'stays'
  end

  def test_what_other_gems_bring_along_is_no_work
    status, report = examine({}, named: %w[rspec-its], needs: { 'rspec-its' => %w[rspec-core], 'rspec-core' => [] })

    assert_equal 0, status
    assert_includes report, "in the bundle for other gems' sake, not used: rspec-core"
  end

  def test_what_leaves_with_a_removed_gem_is_not_mentioned
    report = examine({}, named: %w[factory_bot_rails],
                         needs: { 'factory_bot_rails' => %w[factory_bot], 'factory_bot' => [] }).last

    assert_includes report, 'bundle remove factory_bot_rails'
    refute_includes report, 'not used'
  end

  # Bundler puts the later gem's files first, whatever we do once we are loaded.
  def test_what_is_found_before_ours_is_not_called_unused
    report = with_minitest_ahead({ 'test/test_helper.rb' => "require 'minitest/autorun'\n" }).last

    assert_includes report, 'found before ours until something loads fast_rspec: minitest'
    refute_includes report, 'not used'
  end

  def test_files_that_would_start_the_suite_on_upstream_are_named_with_the_line_to_add
    { "require 'json'\nrequire 'minitest/autorun'\n" => 1, "require 'reporters'\n" => 1,
      "require 'fast_rspec'\nrequire 'minitest/autorun'\n" => 0,
      "begin\n  require \"fast_rspec\"\nrescue LoadError\nend\nrequire 'reporters'\n" => 0 }.each do |helper, todo|
      status, report = with_minitest_ahead({ 'test/test_helper.rb' => helper,
                                             'test/a_test.rb' => "require 'test_helper'\nrequire 'minitest/mock'\n" })

      assert_equal todo, status, helper
      assert_equal todo, report.scan("make `require 'fast_rspec'` the first line of test/test_helper.rb, or").size
    end
  end

  # What loaded upstream's first starts over with ours, where the system says how it was started.
  def test_files_that_get_ours_in_the_end_are_named_only_where_nothing_starts_over
    files = { 'test/test_helper.rb' => "require 'fast_rspec'\n",
              'test/test_a.rb' => "require 'minitest/autorun'\nrequire 'test_helper'\n" }

    { files => '', files.merge('test/test_b.rb' => "require 'minitest/autorun'\n") => 'test/test_b.rb',
      files.merge('test/test_helper.rb' => '') => 'test/test_a.rb' }.each do |tests, named|
      assert_equal named, misled(tests)
    end
    assert_equal 'test/test_a.rb', misled(files, starts_over: false)
  end

  # It loads Minitest before any file of the project, unless told otherwise.
  def test_minitests_own_rake_task_is_named_where_nothing_starts_over
    task = "require 'minitest/test_task'\nMinitest::TestTask.create { |t| t.warning = true }\n"
    todo = "add `t.test_prelude = 'require \"fast_rspec\"'` to the Minitest::TestTask in Rakefile, or upstream's"
    ours = "require 'fast_rspec'\n"
    { [task, ours, false] => true, [task, ours, true] => false, [task, '', true] => true,
      ["#{task}# test_prelude", '', false] => false }
      .each do |(rakefile, helper, starts_over), named|
        report = with_minitest_ahead({ 'Rakefile' => rakefile, 'test/test_helper.rb' => helper },
                                     starts_over: starts_over).last

        assert_equal named, report.include?(todo), report
      end
  end

  # Upstream's simplecov counts nothing of what our workers cover, whatever comes after it.
  def test_a_battery_that_is_loaded_too_early_is_named_even_if_ours_follow
    Dir.mktmpdir do |gem|
      File.write("#{gem}/simplecov.rb", '')
      report = examine({ 'test/test_helper.rb' => "require 'simplecov'\nrequire 'fast_rspec'\n" },
                       named: %w[fast_rspec cobertura], load_path: [['simplecov', gem]],
                       needs: { 'cobertura' => %w[simplecov], 'simplecov' => [], 'fast_rspec' => [] }).last

      assert_includes report, "first line of test/test_helper.rb, or upstream's simplecov is loaded there"
    end
  end

  # Its Rake task runs upstream's command, which hands over to ours once a helper loads it.
  def test_the_rake_task_of_upstream_matters_only_if_no_helper_loads_ours
    Dir.mktmpdir do |gem|
      FileUtils.mkdir_p("#{gem}/rspec/core")
      %w[core core/rake_task].each { |feature| File.write("#{gem}/rspec/#{feature}.rb", '') }
      told = ['', "require 'fast_rspec'\n"].map do |helper|
        examine({ 'Rakefile' => "require 'rspec/core/rake_task'\n", 'spec/spec_helper.rb' => helper },
                named: %w[fast_rspec rspec-its], load_path: [['rspec-core', gem]],
                needs: { 'rspec-its' => %w[rspec-core], 'rspec-core' => [], 'fast_rspec' => [] })
          .last.include?('the first line of Rakefile')
      end

      assert_equal [true, false], told
    end
  end

  # `bundle remove` is the other item, and all it takes unless a gem that stays needs the removed one.
  def test_a_file_is_not_named_for_a_gem_that_is_to_be_removed
    files = { 'test/test_helper.rb' => "require 'reporters'\n" }

    refute_includes with_minitest_ahead(files, named: %w[fast_rspec minitest]).last, 'the first line'
    assert_includes with_minitest_ahead(files, named: %w[fast_rspec minitest reporters]).last, 'the first line'
  end

  def test_many_such_files_are_summed_up
    files = (1..5).to_h { |number| ["test/#{number}_test.rb", "require 'minitest/autorun'"] }

    assert_includes with_minitest_ahead(files).last, 'the first line of test/1_test.rb, test/2_test.rb and 3 more,'
  end

  def test_one_class_that_makes_the_whole_run_serial_is_named
    files = { 'bin/rails' => '', 'test/test_helper.rb' => "parallelize(workers: :number_of_processors)\n" }
    slow = { 'test/a_test.rb' => "class ATest\n  parallelize workers: 1\nend\n" }

    refute_includes examine(files).last, 'one at a time'
    assert_includes examine(files.merge(slow)).last,
                    ', one at a time: `parallelize(workers: 1)` in test/a_test.rb:2 holds for the whole run'
  end

  def test_the_ci_of_the_repository_around_the_project_is_read
    Dir.mktmpdir do |repository|
      FileUtils.mkdir_p(%w[.git .github/workflows apps/shop/bin].map { |directory| "#{repository}/#{directory}" })
      File.write("#{repository}/apps/shop/bin/rails", '')
      File.write("#{repository}/.github/workflows/shop.yml",
                 "working-directory: apps/shop\nrun: parallel_test\nPARALLEL_WORKERS: '1'\n")
      File.write("#{repository}/.github/workflows/other.yml", "run: parallel_test\n")
      report = examine_in("#{repository}/apps/shop").last

      assert_includes report, '../../.github/workflows/shop.yml:3 sets PARALLEL_WORKERS to 1'
      assert_equal %w[../../.github/workflows/shop.yml:2], report.scan(/(\S+) calls parallel_test/).flatten
    end
  end

  def test_binstubs_of_our_own_are_fine
    stubs = %w[rspec minitest].to_h { |name| ["bin/#{name}", "load Gem.bin_path(\"fast_rspec\", \"#{name}\")"] }

    assert_equal 0, examine(stubs).first
  end

  def test_an_installed_rspec_command_of_upstream_is_reported
    Tempfile.create do |command|
      command.write("Gem.activate_and_load_bin_path('rspec-core', 'rspec', version)")
      command.close

      reported = ['', "require 'fast_rspec'", "require_relative '../config/environment'"].map do |helper|
        files = { 'spec/models/a_spec.rb' => '', 'spec/spec_helper.rb' => helper }
        examine(files, rspec_command: command.path).last.include?('`bundle exec rspec` starts the upstream gem')
      end

      assert_equal [true, false, false], reported
    end
  end

  def test_binstubs_and_commands_of_the_old_stack_are_found
    status, report = examine({ 'bin/rspec' => 'load Gem.bin_path("rspec-core", "rspec")',
                               '.github/workflows/ci.yml' => "steps:\n  - run: bundle exec parallel_rspec spec\n" })

    assert_equal 1, status
    assert_includes report, 'bin/rspec would start the upstream gem: write `fast_rspec` in place of `rspec-core`'
    assert_includes report, '.github/workflows/ci.yml:2 calls parallel_rspec'
  end

  # That goes on working, so it is no reason for the exit code to say that something is left to do.
  def test_what_divides_the_suite_among_machines_has_a_replacement
    status, report = examine({ '.circleci/config.yml' => "a: circleci tests split\nb: circleci tests split\n",
                               '.gitlab-ci.yml' => 'rake knapsack:rspec', 'bin/ci' => 'rspec --only-groups' })
    lines = report.scan(/^  (\S+) divides the suite with ([\w ]+): `fast_rspec --partition` can do that/)

    assert_equal [['.circleci/config.yml:1', 'circleci tests split'], ['.gitlab-ci.yml:1', 'knapsack']], lines
    assert_equal 0, status
  end

  def test_a_rails_suite_that_never_asks_for_workers_is_said_to_run_serially
    serial, parallel = ['', '  parallelize(workers: 4)'].map do |line|
      examine({ 'bin/rails' => '', 'test/a_test.rb' => '', 'test/test_helper.rb' => line }).last
    end

    assert_includes serial, 'test/, 1 file, one at a time: test_helper.rb does not call `parallelize`'
    refute_includes parallel, 'one at a time'
  end

  def test_the_command_reports_on_the_project_it_is_run_in
    out = StringIO.new
    Dir.mktmpdir { |dir| Dir.chdir(dir) { FastRspec::CLI.new(['doctor'], out: out).run } }

    assert_match(/\Afast_rspec #{Regexp.escape(FastRspec::VERSION)} on #{RUBY_ENGINE}/o, out.string)
  end

  private

  def with_plugin(gem, code, helper)
    Dir.mktmpdir do |lib|
      FileUtils.mkdir_p("#{lib}/minitest")
      File.write("#{lib}/minitest/ci.rb", code)
      File.write("#{lib}/minitest/ci_plugin.rb", '')
      examine({ 'test/test_helper.rb' => helper }, load_path: [[gem, lib]]).last
    end
  end

  # The files that are said to load upstream's Minitest.
  def misled(files, **)
    with_minitest_ahead(files, **).last[/the first line of (.*), or upstream's minitest/, 1].to_s
  end

  def with_minitest_ahead(files, named: %w[fast_rspec reporters], **)
    Dir.mktmpdir do |gems|
      { 'reporters' => 'reporters', 'minitest' => 'minitest', 'ours' => 'minitest' }.each do |dir, feature|
        FileUtils.mkdir_p("#{gems}/#{dir}/minitest")
        ["#{feature}.rb", 'minitest/autorun.rb'].each { |file| File.write("#{gems}/#{dir}/#{file}", '') }
      end
      File.delete("#{gems}/reporters/minitest/autorun.rb")
      File.write("#{gems}/ours/fast_rspec.rb", '')
      load_path = [%w[reporters reporters], %w[minitest minitest], %w[fast_rspec ours]]
                  .map { |gem, dir| [gem, "#{gems}/#{dir}"] }
      examine(files, **, named: named, load_path: load_path,
                         needs: { 'reporters' => %w[minitest], 'minitest' => [], 'fast_rspec' => [] })
    end
  end
end
