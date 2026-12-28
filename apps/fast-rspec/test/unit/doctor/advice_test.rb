# frozen_string_literal: true

require 'test_helper'
require_relative 'support/examination'

# What the doctor says beside its list, to somebody who has just begun or wonders about a message.
class DoctorAdviceTest < Minitest::Test
  include DoctorExamination

  def test_a_project_without_tests_hears_how_to_begin
    { { 'core/spec/models/a_spec.rb' => '', 'api/test/a_test.rb' => '' } =>
        'Nothing left to do here. The tests are in api, core: run the doctor there too.',
      {} => 'No tests yet: `rspec --init` sets up RSpec, test/test_helper.rb is where Minitest begins.',
      { 'Gemfile' => '' } =>
        'No tests yet: `bundle exec rspec --init` sets up RSpec, test/test_helper.rb is where Minitest begins.',
      { 'bin/rails' => '', 'test/test_helper.rb' => '' } =>
        'No tests yet: `bin/rails generate rspec:install` sets up RSpec, test/test_helper.rb is there for Minitest.',
      { 'spec/spec_helper.rb' => '' } => 'Nothing left to do but to write the first test.',
      { 'spec/a_spec.rb' => '' } => 'Nothing left to do.',
      { 'test/spec_a.rb' => '' } => 'Nothing left to do.' }.each do |files, words|
      status, report = examine(files)

      assert_equal 0, status
      assert_includes report.lines.last, words
    end
  end

  def test_one_worker_has_a_reason_and_no_pool
    with_workers = lambda do |count, **asked|
      config = FastRspec::Configuration.new
      config.instance_variable_set(:@workers, count)
      config.instance_variable_set(:@workers_forced, asked.fetch(:forced, false))
      config.instance_variable_set(:@divided, asked.fetch(:divided, false))
      FastRspec.stub(:configuration, config) { examine({}).last.lines.first[/: (.*)$/, 1] }
    end

    assert_equal ['1 worker, because there is one CPU to use', '1 worker, as asked for',
                  '1 worker, because TEST_ENV_NUMBER or PARALLEL_TEST_GROUPS is set'],
                 [with_workers.call(1), with_workers.call(1, forced: true), with_workers.call(1, divided: true)]
    assert_match(/\A2 workers \((?:forked processes|threads)\)\z/, with_workers.call(2))
  end

  # The run said so once, and the log is nothing to read.
  def test_files_that_run_apart_after_a_clash_are_listed_until_that_is_over
    log = "# log\n0.1\t1\tA3\tspec/b_spec.rb\tB\n0.1\t1\tFA1\tspec/a_spec.rb\tA\n0.1\t1\tA0\tspec/c_spec.rb\tC\n"
    status, report = examine({ 'spec/a_spec.rb' => '', 'tmp/fast_rspec/runtime.log' => log })

    assert_equal 0, status
    assert_includes report, 'passed alone: spec/a_spec.rb, spec/b_spec.rb. Give each test a file, a directory or a port'
    refute_includes examine({ 'spec/a_spec.rb' => '' }).last, 'run apart'
  end

  # No message of a run says so.
  def test_a_rake_task_that_starts_ruby_twice_is_named
    task = "require 'rspec/core/rake_task'\nRSpec::Core::RakeTask.new\n"
    ours = "require 'fast_rspec'\n"
    specs = { 'spec/spec_helper.rb' => ours, 'spec/a_spec.rb' => "require 'spec_helper'\n" }
    { { 'Rakefile' => task } => true, { 'Rakefile' => "#{ours}#{task}" } => false,
      { 'Rakefile' => task, 'spec/spec_helper.rb' => '' } => false,
      { 'Rakefile' => task, 'bin/rails' => '' } => false }.each do |files, named|
      status, report = with_rspec_ahead(specs.merge(files))

      assert_equal named, report.include?('the task in Rakefile starts Ruby twice'), report
      assert_equal 0, status if named
    end
  end

  # Bundler's own advice, a binstub, does not help.
  def test_the_remark_about_two_commands_is_explained_where_it_comes
    bundle = { named: %w[fast_rspec rspec-its], needs: { 'rspec-its' => %w[rspec-core], 'rspec-core' => [] } }
    said = [examine({ 'spec/a_spec.rb' => '' }, **bundle), examine({ 'test/a_test.rb' => '' }, **bundle),
            examine({ 'spec/a_spec.rb' => '' })].map { |_, report| report.include?('two `rspec` commands') }

    assert_equal [true, false, false], said
  end

  private

  # In a bundle that has upstream's rspec-core for the sake of another gem.
  def with_rspec_ahead(files)
    Dir.mktmpdir do |gem|
      FileUtils.mkdir_p("#{gem}/rspec/core")
      %w[core core/rake_task].each { |feature| File.write("#{gem}/rspec/#{feature}.rb", '') }
      examine(files, named: %w[fast_rspec rspec-its], load_path: [['rspec-core', gem]],
                     needs: { 'rspec-its' => %w[rspec-core], 'rspec-core' => [], 'fast_rspec' => [] })
    end
  end
end
