# frozen_string_literal: true

require 'test_helper'
require 'fileutils'
require 'stringio'
require 'tmpdir'

class DoctorTest < Minitest::Test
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

  def test_what_other_gems_bring_along_is_no_work
    status, report = examine({}, named: %w[rspec-its], needs: { 'rspec-its' => %w[rspec-core], 'rspec-core' => [] })

    assert_equal 0, status
    assert_includes report, "in the bundle for other gems' sake, not used: rspec-core"
  end

  def test_binstubs_and_commands_of_the_old_stack_are_found
    status, report = examine({ 'bin/rspec' => 'load Gem.bin_path("rspec-core", "rspec")',
                               '.github/workflows/ci.yml' => "steps:\n  - run: bundle exec parallel_rspec spec\n" })

    assert_equal 1, status
    assert_includes report, 'bin/rspec would start the upstream gem: bundle binstubs fast_rspec --force'
    assert_includes report, '.github/workflows/ci.yml:2 calls parallel_rspec'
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

  def examine(files, named: [], needs: {})
    Dir.mktmpdir do |root|
      files.each do |name, content|
        FileUtils.mkdir_p(File.dirname(File.join(root, name)))
        File.write(File.join(root, name), content)
      end
      out = StringIO.new
      [FastRspec::Doctor.new(root: root, bundle: Bundle.new(named, needs), out: out).run, out.string]
    end
  end
end
