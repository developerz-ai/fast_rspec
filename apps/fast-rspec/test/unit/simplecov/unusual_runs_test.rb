# frozen_string_literal: true

require 'test_helper'
require_relative 'support/project'

class SimpleCovUnusualRunsTest < Minitest::Test
  parallelize_me! # each test runs its code in a process of its own

  include CoverageProject

  START = "require 'simplecov'; SimpleCov.command_name 'suite'; "

  # rspec-conductor's workers do that before they exit.
  def test_oneshot_rejects_incompatible_early_measurement
    in_project do |run|
      result = run.call(<<~RUBY)
        require 'simplecov'
        measurement = FastRspec::Batteries::SimpleCov::Measurement
        measurement.start_early
        begin
          measurement.start([:oneshot_line])
        rescue => e
          puts e.message
        end
      RUBY

      assert_includes result.out, 'oneshot_line cannot be enabled after early coverage'
    end
  end

  def test_unknown_coverage_criterion_raises_a_clear_error
    in_project do |run|
      result = run.call(<<~RUBY)
        require 'simplecov'
        begin
          FastRspec::Batteries::SimpleCov::Measurement.start([:missing])
        rescue => e
          puts "\#{e.class}: \#{e.message}"
        end
      RUBY

      assert_includes result.out, 'Unknown coverage criterion'
    end
  end

  def test_a_suite_that_closed_its_output_still_reports_and_is_judged
    in_project do |run|
      result = run.call("#{START} SimpleCov.start { minimum_coverage 90 }; require 'calculator'; " \
                        '$stdout.close; $stderr.close')

      assert_equal 2, result.status.exitstatus
      assert_includes result.report, 'calculator'
    end
  end

  # simplecov/no_defaults loads no formatter, and the end of the run asks for the last report.
  def test_no_defaults_ends_without_a_report
    in_project do |run|
      result = run.call("require 'simplecov/no_defaults'; #{START} SimpleCov.start; require 'calculator'")

      assert_equal ['', 0], [result.err, result.status.exitstatus]
      refute_path_exists "#{result.dir}/coverage/index.html"
    end
  end

  def test_settings_for_what_we_do_not_offer_say_so_and_keep_the_coverage
    in_project do |run|
      result = run.call("#{START} SimpleCov.start { track_tests; production_coverage 'p.json' }; require 'calculator'")

      assert_includes result.err, 'has no `track_tests`: the report does not tell which test covered a line.'
      assert_includes result.err, 'has no `production_coverage`: the report leaves production coverage out.'
      assert_includes result.err, 'Line coverage: 3 / 7'
    end
  end

  KINDS_OF_BRANCHES = <<~RUBY
    def kinds(a = nil, b = nil)
      unless a then 1 else 2 end
      case a when 1 then b&.to_s when 2, 3 then b ? 4 : 5 end
      case [a]
      in [Integer => c] if c > 1 then c
      in _ then 0
      end
      return 6 if b && (a ? b : nil)
    ensure
      kinds(1) while a == 2
    end
  RUBY

  # One process loads a file, another only lists it. If they name its branches differently, the
  # merged report has each of them twice.
  def test_static_extraction_does_not_execute_inline_begin_blocks
    in_project do |run|
      result = run.call(<<~RUBY)
        require 'simplecov/no_defaults'
        SimpleCov::StaticCoverageExtractor.call('1; BEGIN { File.write("executed", "yes") }')
        puts File.exist?('executed')
      RUBY

      assert_equal "false\n", result.out
    end
  end

  def test_a_file_nothing_loads_has_the_branches_ruby_gives_a_loaded_one
    skip 'Coverage has no branches here' unless RUBY_ENGINE == 'ruby'

    in_project('lib/kinds.rb' => KINDS_OF_BRANCHES) do |run|
      result = run.call(<<~RUBY)
        require 'simplecov/no_defaults'
        listed = SimpleCov::StaticCoverageExtractor.call(File.read('lib/kinds.rb'))['branches']
        Coverage.start(branches: true)
        require 'kinds'
        loaded = Coverage.result.fetch(File.expand_path('lib/kinds.rb'))[:branches]
        p loaded.size, loaded == listed
      RUBY

      assert_equal "8\ntrue\n", result.out, result.err
    end
  end
end
