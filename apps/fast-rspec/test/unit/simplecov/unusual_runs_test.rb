# frozen_string_literal: true

require 'test_helper'
require_relative 'support/project'

class SimpleCovUnusualRunsTest < Minitest::Test
  parallelize_me! # each test runs its code in a process of its own

  include CoverageProject

  START = "require 'simplecov'; SimpleCov.command_name 'suite'; "

  # rspec-conductor's workers do that before they exit.
  def test_a_suite_that_closed_its_output_still_reports_and_is_judged
    in_project do |run|
      result = run.call("#{START} SimpleCov.start { minimum_coverage 90 }; require 'calculator'; " \
                        '$stdout.close; $stderr.close')

      assert_equal 2, result.status.exitstatus
      assert_includes result.report, 'calculator'
    end
  end

  # As undercover does, to list the files that filters leave out, but not those outside of `cover`.
  def test_a_tool_may_watch_what_the_filters_leave_out
    in_project('lib/generated.rb' => "class Generated; end\n", 'other.rb' => "class Other; end\n") do |run|
      result = run.call(<<~RUBY)
        #{START}
        SimpleCov::Result.prepend(Module.new do
          def apply_filters!(filters)
            before = @files.to_a
            super
            puts "\#{filters.include?(SimpleCov.filters.last)} \#{(before - @files.to_a).map(&:project_filename)}"
          end
        end)
        SimpleCov.start { add_filter('generated'); cover('lib/**/*.rb') }
        %w[calculator generated ./other].each { |file| require file }
      RUBY

      assert_includes result.out, 'true ["lib/generated.rb"]'
    end
  end

  # undercover wants these of the gem simplecov_json_formatter, which it brings along.
  def test_the_files_of_the_json_formatters_gem_are_not_hidden
    in_project('gem/simplecov_json_formatter/result_exporter.rb' => 'puts :theirs') do |run|
      result = run.call("$LOAD_PATH.push(File.expand_path('gem')); require 'simplecov'; " \
                        "require 'simplecov_json_formatter/result_exporter'")

      assert_includes result.out, 'theirs'
    end
  end

  def test_storing_no_result_leaves_the_stored_ones_alone
    in_project do |run|
      stored = run.call("#{START} SimpleCov.start; require 'calculator'").resultset
      result = run.call("require 'simplecov'; SimpleCov::ResultMerger.store_result({})")

      assert_equal ['', 0], [result.err, result.status.exitstatus]
      assert_equal stored, result.resultset
    end
  end

  # The report says when it was written. The time of its file comes from a clock that lags a little.
  def test_overwriting_the_report_of_a_run_that_ended_meanwhile_is_said
    warnings = [60, -60].map do |seconds|
      in_project do |run|
        run.call(<<~RUBY).err
          #{START} SimpleCov.start; require 'calculator'; require 'time'
          Dir.mkdir('coverage')
          meta = { timestamp: (Time.now + #{seconds}).iso8601, command_name: 'another' }
          File.write('coverage/coverage.json', JSON.generate(meta: meta))
          File.utime(*[SimpleCov.process_start_time - 0.002] * 2, 'coverage/coverage.json')
        RUBY
      end
    end

    assert_includes warnings.first, 'loses coverage data from a concurrent test run'
    refute_includes warnings.last, 'concurrent'
  end

  # Two runs of a suite that follow each other at once: the second does not add to the first one's result.
  def test_a_result_from_the_moment_the_run_began_is_an_earlier_runs
    in_project do |run|
      result = run.call(<<~RUBY)
        require 'simplecov'
        SimpleCov.process_start_time = Time.at(100)
        { 'one' => [1, 0], 'two' => [0, 1] }.each do |run_id, lines|
          entry = { 'coverage' => { 'a.rb' => { 'lines' => lines } }, 'timestamp' => 100.0, 'run_id' => run_id }
          SimpleCov::ResultMerger.store_result('suite' => entry)
        end
      RUBY

      assert_equal({ 'a.rb' => { 'lines' => [0, 1] } }, result.resultset.dig('suite', 'coverage'), result.err)
    end
  end

  # simplecov 1.3.2 also raises where a profile is required before simplecov itself.
  def test_a_profile_that_is_required_alone
    in_project do |run|
      result = run.call("begin; require 'simplecov/profiles/strict'; rescue NameError => e; puts e.message; end; " \
                        "require 'simplecov/no_defaults'; SimpleCov.load_profile('strict'); " \
                        'p SimpleCov.minimum_coverage[:line], SimpleCov.profiles.keys')

      assert_match(/\Auninitialized constant SimpleCov\n100\n\[:strict\]\n\z/, result.out, result.err)
    end
  end

  # Only what a project asks for is defined, so its own profile may have the name of one that we bring.
  def test_a_projects_own_rails_profile
    in_project do |run|
      result = run.call("#{START} SimpleCov.profiles.define('rails') { minimum_coverage 90 }; " \
                        "SimpleCov.start 'rails'; p SimpleCov.profiles.keys, SimpleCov.minimum_coverage[:line], " \
                        'SimpleCov.groups.size')

      assert_equal "[:bundler_filter, :hidden_filter, :root_filter, :test_frameworks, :rails]\n" \
                   "90\n0\n", result.out, result.err
    end
  end

  # 0.22 has it from the start.
  def test_the_rails_profile_is_there_for_who_looks_it_up
    in_project do |run|
      result = run.call("#{START} p SimpleCov.profiles[:rails].class, SimpleCov.profiles[:other]")

      assert_equal "Proc\nnil\n", result.out, result.err
    end
  end

  # What upstream says of a history that is no JSON. It raises for one that is JSON and no object.
  def test_a_history_that_is_something_else_starts_afresh
    others = ['1', '"text"', '[]', '{"simplecov_history": 1}', '{"simplecov_history": {"entries": null}}', '{']
    in_project do |run|
      result = run.call(<<~RUBY)
        #{START} SimpleCov.start; require 'calculator'
        Dir.mkdir('coverage')
        [*#{others.inspect}, 'null'].each do |text|
          File.write('coverage/.history.json', text)
          p SimpleCov::History.read
        end
      RUBY
      history = JSON.parse(File.read("#{result.dir}/coverage/.history.json"))

      assert_equal ["[]\n" * 7, 0], [result.out, result.status.exitstatus], result.err
      assert_operator result.err.scan('history.json failed, starting a fresh history').size, :>, 7
      assert_equal 1, history.dig('simplecov_history', 'entries').size
    end
  end

  # As in resultsets from before 0.18. simplecov 1.3.2 takes them from its files, as we do, but not here.
  def test_a_result_of_lines_alone_can_be_stored
    in_project do |run|
      result = run.call(<<~RUBY)
        require 'simplecov'
        lines = { File.expand_path('lib/calculator.rb') => [1, nil, 0] }
        SimpleCov::ResultMerger.store_result(SimpleCov::Result.new(lines, command_name: 'suite'))
      RUBY

      assert_equal [{ 'lines' => [1, nil, 0] }], result.resultset.dig('suite', 'coverage')&.values, result.err
    end
  end

  # simplecov 1.3.2 takes the root off as text as well. Files beside the root never get that far.
  def test_the_project_path_of_a_file_beside_the_root
    in_project do |run|
      result = run.call(<<~RUBY)
        require 'simplecov'
        SimpleCov.root '/app'
        files = %w[/app/a.rb /appa.rb]
        puts files.map { |path| SimpleCov::SourceFile.new(path, {}).project_filename }.join(' ')
        puts SimpleCov::UselessResultsRemover.call(files.to_h { |path| [path, {}] }).keys
      RUBY

      assert_equal "a.rb a.rb\n/app/a.rb\n", result.out, result.err
    end
  end

  def test_a_report_in_a_relative_directory
    in_project do |run|
      result = run.call("#{START} SimpleCov.formatter = SimpleCov::Formatter::JSONFormatter.new(output_dir: '.'); " \
                        "SimpleCov.start; require 'calculator'")

      assert_equal 0, result.status.exitstatus, result.err
      assert_includes result.err, 'Coverage report generated for suite to ./coverage.json'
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
      result = run.call("#{START} SimpleCov.start { track_tests; self.production_coverage = 'p.json' }; " \
                        "require 'calculator'")

      assert_includes result.err, 'has no `track_tests`: the report does not tell which test covered a line.'
      assert_includes result.err, 'has no `production_coverage`: the report leaves production coverage out.'
      assert_includes result.err, 'Line coverage: 3 / 7'
    end
  end

  # As with upstream's when no test was tracked.
  def test_formatters_that_ask_for_what_we_do_not_offer_get_nothing
    in_project do |run|
      result = run.call("#{START} SimpleCov.start; p SimpleCov.track_tests?, SimpleCov.result.contexts")

      assert_equal "false\nnil\n", result.out, result.err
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

  # A `BEGIN` block runs before anything else, wherever it stands.
  def test_listing_the_branches_of_a_file_runs_none_of_it
    skip 'Coverage has no branches here' unless RUBY_ENGINE == 'ruby'

    in_project do |run|
      result = run.call(<<~'RUBY')
        require 'simplecov/no_defaults'
        ["BEGIN { puts :ran }", "1; BEGIN { puts :ran }", ":BEGIN; def a = 1", "=begin\nBEGIN {\n=end\ndef a = 1"].each do |source|
          p SimpleCov::StaticCoverageExtractor.call(source)['methods'].size
        end
      RUBY

      assert_equal "0\n0\n1\n1\n", result.out, result.err
    end
  end

  def test_a_combiner_that_is_required_alone
    in_project do |run|
      result = run.call(<<~RUBY)
        require 'simplecov/combine/methods_combiner'
        method = '["Calculator", :sign, 2, 2, 8, 5]'
        p SimpleCov::Combine::MethodsCombiner.combine({ method => 1 }, { method => 2 }).values
      RUBY

      assert_equal "[3]\n", result.out, result.err
    end
  end
end
