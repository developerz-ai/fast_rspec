# frozen_string_literal: true

require 'test_helper'
require 'json'
require_relative '../support/executable'

# What the command takes from the .simplecov of a project.
class SimpleCovCLISettingsTest < Minitest::Test
  parallelize_me!
  include CoverageExecutable

  REPORT = '{"coverage":{"lib/a.rb":{"lines":[0],"total_lines":1,"covered_lines":0,"lines_covered_percent":0.0}}}'
  ROW = "  0.00%  0/1  lib/a.rb\n"

  # A `start` in it neither measures nor reports.
  def test_the_directory_of_the_reports
    settings = "require 'simplecov'\nSimpleCov.start('rails') { coverage_dir 'reports' }"
    in_directory('.simplecov' => settings, 'reports/coverage.json' => REPORT) do |dir|
      assert_equal [ROW, '', 0], simplecov_in(dir, 'uncovered')
      assert_includes simplecov_in(dir, 'open', '--help').first, 'Open PATH instead of reports/index.html'
      assert_equal %w[coverage.json], Dir.children("#{dir}/reports")
    end
  end

  def test_from_below_the_project
    in_directory('.simplecov' => "SimpleCov.coverage_dir 'reports'", 'sub/reports/coverage.json' => REPORT) do |dir|
      assert_equal [ROW, '', 0], simplecov_in("#{dir}/sub", 'uncovered')
    end
  end

  def test_the_file_can_tell_who_reads_it
    settings = "SimpleCov.coverage_dir ENV['SIMPLECOV_CLI'] ? 'reports' : 'other'\nSimpleCov.color true"
    in_directory('.simplecov' => settings, 'reports/coverage.json' => REPORT) do |dir|
      assert_equal ["\e[31m  0.00%\e[0m  0/1  lib/a.rb\n", '', 0], simplecov_in(dir, 'uncovered')
      assert_equal [ROW, '', 0], simplecov_in(dir, 'uncovered', '--no-color')
    end
  end

  def test_a_file_with_a_mistake
    settings = "SimpleCov.coverage_dir 'reports'\nraise 'oh'"

    in_directory('.simplecov' => settings, 'coverage/coverage.json' => REPORT) do |dir|
      assert_equal [ROW, "simplecov: failed to read coverage_dir from #{dir}/.simplecov: RuntimeError: oh\n", 0],
                   simplecov_in(dir, 'uncovered')
    end
  end

  # As the plain `ruby` of a container without LANG has it.
  def test_names_that_are_not_ascii_without_a_utf8_locale
    in_directory do |dir|
      report = JSON.generate(coverage: { "#{dir}/Größe/lib/ä.rb" => { lines: [1, 0], source: %w[ä ö] } })
      write(dir, 'Größe/coverage/coverage.json' => report)
      locale = { 'LC_ALL' => 'C', 'LANG' => 'C' }

      assert_equal ["lib/ä.rb:2\n", '', 0], simplecov_in("#{dir}/Größe", 'show', '--uncovered-only', env: locale)
      next unless RUBY_ENGINE == 'ruby' # the others have put something else in place of an argument's `ä`

      assert_equal ["1  1  ä\n2  0  ö\n      ^ missed\n", '', 0],
                   simplecov_in("#{dir}/Größe", 'show', 'lib/ä.rb', env: locale)
    end
  end
end
