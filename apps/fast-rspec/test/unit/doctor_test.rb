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
    { ["SimpleCov.start do\n  minimum_coverage 90\nend\n", '0.22.0'] => true,
      ["SimpleCov.start { minimum_coverage 90 }\n", '0.22.0'] => true,
      ["SimpleCov.minimum_coverage 90\n", '1.3.2'] => false }.each do |(setup, version), told|
      report = examine({ '.simplecov' => setup }, named: %w[simplecov],
                                                  versions: { 'simplecov' => Gem::Version.new(version) }).last

      assert_equal told, report.include?('check `minimum_coverage` in .simplecov against the first report')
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

  # Without `parallelize` ours runs the classes in workers, so there is nothing to say.
  def test_one_class_that_makes_the_whole_run_serial_is_named
    files = { 'bin/rails' => '', 'test/test_helper.rb' => "parallelize(workers: :number_of_processors)\n" }
    slow = { 'test/a_test.rb' => "class ATest\n  parallelize workers: 1\nend\n" }

    [files, { **files, 'test/test_helper.rb' => '', 'test/a_test.rb' => '' }].each do |parallel|
      refute_includes examine(parallel).last, 'one at a time'
    end
    assert_includes examine(files.merge(slow)).last,
                    ', one at a time: `parallelize(workers: 1)` in test/a_test.rb:2 holds for the whole run'
  end

  # Only Rails' `parallelize` reads PARALLEL_WORKERS.
  def test_the_ci_of_the_repository_around_the_project_is_read
    Dir.mktmpdir do |repository|
      directories = %w[.git .github/workflows apps/shop/bin apps/shop/test]
      FileUtils.mkdir_p(directories.map { |directory| "#{repository}/#{directory}" })
      File.write("#{repository}/apps/shop/bin/rails", '')
      File.write("#{repository}/.github/workflows/shop.yml",
                 "working-directory: apps/shop\nrun: parallel_test\nPARALLEL_WORKERS: '1'\n")
      File.write("#{repository}/.github/workflows/other.yml", "run: parallel_test\n")
      before = examine_in("#{repository}/apps/shop").last
      File.write("#{repository}/apps/shop/test/test_helper.rb", 'parallelize')
      report = examine_in("#{repository}/apps/shop").last

      refute_includes before, 'PARALLEL_WORKERS'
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
        starts_upstream?(files, command.path)
      end

      assert_equal [true, false, false], reported
    end
  end

  # It is there for another project then. In this bundle it finds no rspec-core, and Bundler has it run ours.
  def test_an_installed_rspec_command_of_upstream_does_no_harm_without_its_gem
    Tempfile.create do |command|
      command.write("Gem.activate_and_load_bin_path('rspec-core', 'rspec', version)")
      command.close
      without = { named: %w[fast_rspec], needs: { 'fast_rspec' => [] } }
      leaving = { named: %w[fast_rspec rspec], needs: { 'rspec' => %w[rspec-core], 'rspec-core' => [] } }

      [without, leaving].each do |bundle|
        refute starts_upstream?({ 'spec/a_spec.rb' => '' }, command.path, **bundle), bundle
      end
    end
  end

  # One that nothing requires, in no file that could, does not load ours.
  def test_a_helper_that_is_left_over_does_not_count
    Tempfile.create do |command|
      command.write("Gem.activate_and_load_bin_path('rspec-core', 'rspec', version)")
      command.close
      files = { 'spec/a_spec.rb' => "require 'spec_helper'\n", 'spec/spec_helper.rb' => '',
                'spec/old_setup.rb' => "require 'fast_rspec'\n" }

      more = [{}, { '.rspec' => "--require old_setup\n" }, { 'spec/spec_helper.rb' => "require_relative 'old_setup'" }]
      reported = more.map do |changes|
        starts_upstream?({ **files, **changes }, command.path)
      end

      assert_equal [true, false, false], reported
    end
  end

  def test_binstubs_and_commands_of_the_old_stack_are_found
    status, report = examine({ 'bin/rspec' => 'load Gem.bin_path("rspec-core", "rspec")',
                               'bin/simplecov' => 'load Gem.bin_path("simplecov", "simplecov")',
                               '.github/workflows/ci.yml' => "steps:\n  - run: bundle exec parallel_rspec spec\n" })

    assert_equal 1, status
    assert_equal [%w[rspec rspec-core], %w[simplecov simplecov]], report.scan(%r{bin/(\w+) would start .+ of `(\S+)`})
    assert_includes report, '.github/workflows/ci.yml:2 calls parallel_rspec'
  end

  # Without the gem these tasks are gone, and nothing else prepares the database that the workers' are made from.
  def test_what_parallel_tests_did_to_each_database_is_to_be_done_to_one
    ci = "- run: rake parallel:create parallel:load_schema[4] parallel:spec\n- run: bin/rails parallel:prepare\n"
    report = examine({ '.gitlab-ci.yml' => ci, 'bin/setup' => "rake 'parallel:rake[db:fixtures:load]'" }).last

    assert_equal [%w[.gitlab-ci.yml:1 parallel:create db:create],
                  %w[.gitlab-ci.yml:1 parallel:load_schema db:schema:load],
                  %w[.gitlab-ci.yml:2 parallel:prepare db:test:prepare],
                  ['bin/setup:1', 'parallel:rake', 'the task in its brackets']],
                 report.scan(/- (\S+) calls (\S+) of parallel_tests: call (.+) instead, with RAILS_ENV=test\./)
    assert_equal [%w[.gitlab-ci.yml:1 parallel:spec]], report.scan(/- (\S+) calls (\S+): rspec, minitest and/)
  end

  # That goes on working, so it is no reason for the exit code to say that something is left to do.
  def test_what_divides_the_suite_among_machines_has_a_replacement
    status, report = examine({ '.circleci/config.yml' => "a: circleci tests split\nb: circleci tests split\n",
                               '.gitlab-ci.yml' => 'rake knapsack:rspec', 'bin/ci' => 'rspec --only-groups' })
    lines = report.scan(/^  (\S+) divides the suite with ([\w ]+): `fast_rspec --partition` can do that/)

    assert_equal [['.circleci/config.yml:1', 'circleci tests split'], ['.gitlab-ci.yml:1', 'knapsack']], lines
    assert_equal 0, status
  end

  def test_the_command_reports_on_the_project_it_is_run_in
    out = StringIO.new
    Dir.mktmpdir { |dir| Dir.chdir(dir) { FastRspec::CLI.new(['doctor'], out: out).run } }

    assert_match(/\Afast_rspec #{Regexp.escape(FastRspec::VERSION)} on #{RUBY_ENGINE}/o, out.string)
  end

  private

  # In a bundle that has upstream's rspec-core for the sake of another gem, unless told otherwise.
  def starts_upstream?(files, command, named: %w[rspec-its],
                       needs: { 'rspec-its' => %w[rspec-core], 'rspec-core' => [] })
    report = examine(files, rspec_command: command, named: named, needs: needs).last
    report.include?('`bundle exec rspec` starts the upstream gem, and no helper in spec/ loads ours')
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
