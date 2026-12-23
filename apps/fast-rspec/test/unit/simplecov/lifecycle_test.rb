# frozen_string_literal: true

require 'test_helper'
require 'yaml'
require_relative 'support/project'

class SimpleCovLifecycleTest < Minitest::Test
  parallelize_me! # each test runs its code in a process of its own

  include CoverageProject

  START = "require 'simplecov'; SimpleCov.command_name 'suite'; "

  # Stream, words and rounding are those of simplecov 1.3.2. 0.22 wrote `Line Coverage: 71.43% (5 / 7)` to stdout. We
  # cannot know which of the two a project had before, being in its bundle in place of either.
  def test_reports_stores_and_remembers_a_run
    in_project do |run|
      result = run.call("#{START} SimpleCov.start; require 'calculator'; Calculator.new.sign(1)")

      assert_equal ['', 0], [result.out, result.status.exitstatus]
      assert_equal "Coverage report generated for suite to coverage/index.html\nLine coverage: 5 / 7 (71.42%)\n",
                   result.err
      assert_equal({ 'result' => { 'line' => 71.42 } }, result.last_run)
    end
  end

  def test_the_resultset_holds_every_lines_hits
    in_project do |run|
      result = run.call("#{START} SimpleCov.start; require 'calculator'; Calculator.new.sign(1)")

      assert_equal [1, 1, 1, 0, nil, 1, nil, nil, nil, 1, 0, nil, nil],
                   result.resultset.dig('suite', 'coverage', "#{result.dir}/lib/calculator.rb", 'lines')
    end
  end

  def test_too_little_coverage_fails_the_run
    in_project do |run|
      low = run.call("#{START} SimpleCov.start { minimum_coverage 90 }; require 'calculator'")

      assert_equal 2, low.status.exitstatus
      assert_includes low.err, 'Line coverage (42.85%) is below the expected minimum coverage (90.00%).'
      refute_path_exists "#{low.dir}/coverage/.last_run.json"
    end
  end

  def test_a_file_below_its_minimum_fails_the_run
    in_project do |run|
      result = run.call("#{START} SimpleCov.start { coverage :line, minimum_per_file: 90 }; require 'calculator'")

      assert_equal 2, result.status.exitstatus
      assert_includes result.err, 'Line coverage by file (42.85%) is below the expected minimum coverage (90.00%) ' \
                                  'in lib/calculator.rb.'
    end
  end

  def test_a_refused_drop_fails_the_run
    in_project do |run|
      run.call("#{START} SimpleCov.start; require 'calculator'; Calculator.new.sign(1)")
      dropped = run.call("#{START} SimpleCov.start { refuse_coverage_drop }; require 'calculator'")

      assert_equal 3, dropped.status.exitstatus
      assert_includes dropped.err, 'Line coverage has dropped by 28.57% since the last time (maximum allowed: 0.00%).'
    end
  end

  def test_the_suites_own_failure_wins
    in_project do |run|
      result = run.call("#{START} SimpleCov.start { minimum_coverage 90 }; exit 5")

      assert_equal 5, result.status.exitstatus
      assert_includes result.err, 'previous error not related to SimpleCov'
    end
  end

  def test_suites_merge_until_the_timeout
    in_project do |run|
      run.call("#{START} SimpleCov.start; require 'calculator'; Calculator.new.sign(1)")
      merged = run.call("#{START} SimpleCov.start; SimpleCov.command_name 'other'; " \
                        "require 'calculator'; Calculator.new.sign(-1)")
      File.write("#{merged.dir}/coverage/.resultset.json",
                 JSON.generate(merged.resultset.transform_values { |suite| suite.merge('timestamp' => 1) }))
      alone = run.call("#{START} SimpleCov.start; SimpleCov.command_name 'third'; require 'calculator'")

      assert_includes merged.err, "generated for other, suite to coverage/index.html\nLine coverage: 6 / 7"
      assert_includes alone.err, 'generated for third to'
      assert_includes alone.err, 'Excluded 2 result(s) older than merge_timeout (600s) from the merged report: ' \
                                 'other, suite.'
    end
  end

  def test_the_resultset_lock_blocks_other_processes
    in_project do |run|
      result = run.call(<<~RUBY)
        require 'simplecov'
        order = File.join(Dir.pwd, 'order')
        child = nil
        SimpleCov::ResultMerger.synchronize_resultset do
          code = "require 'simplecov'; puts 1; $stdout.flush; " \\
                 "SimpleCov::ResultMerger.synchronize_resultset { File.write('order', 'child ', mode: 'a') }"
          child = IO.popen([RbConfig.ruby, *$LOAD_PATH.map { |path| "-I\#{path}" }, '-e', code])
          child.gets
          sleep 0.3
          SimpleCov::ResultMerger.synchronize_resultset { File.write(order, 'parent ', mode: 'a') }
        end
        child.read
        print File.read(order)
      RUBY

      assert_equal 'parent child ', result.out
    end
  end

  def test_project_configuration_file
    in_project('.simplecov' => "SimpleCov.start('rails') { command_name 'from file' }") do |run|
      result = run.call("require 'simplecov'; require 'calculator'")

      assert_includes result.err, 'generated for from file'
      assert_includes result.report, 'id="Libraries"'
    end
  end

  def test_a_broken_configuration_file_warns
    in_project('.simplecov' => 'raise "typo"') do |run|
      assert_includes run.call("require 'simplecov'").err, 'Error occurred while trying to load'
    end
  end

  def test_an_error_in_the_global_configuration_file_is_raised
    in_project('home/.simplecov' => "SimpleCov.command_name 'home'\nraise ArgumentError, 'bad setting'") do |run, dir|
      result = run.call("require 'simplecov'", 'HOME' => "#{dir}/home")

      assert_match(/bad setting \(ArgumentError\)|ArgumentError: bad setting/, result.err) # CRuby | JRuby
      refute_predicate result.status, :success?
    end
  end

  def test_tracked_files_and_nocov
    files = { 'lib/idle.rb' => "# why\n# :nocov:\nputs 1\n# :nocov:\n\nputs 2\n" }
    in_project(files) do |run|
      result = run.call("#{START} SimpleCov.start { cover 'lib/**/*.rb' }; require 'calculator'")

      assert_equal ["#{result.dir}/lib/idle.rb"], result.resultset.dig('suite', 'tracked_files')
      assert_equal [nil, 'ignored', 'ignored', 'ignored', nil, 0], result.json.dig('coverage', 'lib/idle.rb', 'lines')
    end
  end

  # TruffleRuby counts lines only.
  def test_branches_and_methods
    in_project do |run|
      result = run.call(<<~RUBY)
        #{START}
        SimpleCov.start { enable_coverage :branch, :method }
        require 'calculator'
        Calculator.new.sign(1)
      RUBY
      skip if RUBY_ENGINE == 'truffleruby'

      assert_equal({ 'line' => 71.42, 'branch' => 50.0, 'method' => 50.0 }, result.last_run['result'])
      assert_includes result.report, '<code>Calculator#never</code>'
      assert_equal [['Calculator#never', 0], ['Calculator#sign', 1], ['else', 1], ['then', 0]], json_regions(result)
    end
  end

  def test_an_engine_without_branch_coverage_still_reports_lines
    in_project do |run|
      result = run.call(<<~RUBY)
        require 'coverage'
        def Coverage.supported?(mode) = mode == :lines
        #{START}
        SimpleCov.start { enable_coverage :branch; minimum_coverage line: 50, branch: 50 }
        require 'calculator'
        Calculator.new.sign(1)
      RUBY

      assert_includes result.err, 'does not measure branch coverage'
      assert_equal 0, result.status.exitstatus
      assert_equal({ 'line' => 71.42 }, result.last_run['result'])
    end
  end

  def json_regions(result)
    coverage = result.json['coverage'].values.first
    (coverage['branches'] + coverage['methods']).map do |region|
      [region['name'] || region['type'], region['coverage']]
    end.sort
  end

  # Compiled for its branches and methods, not run.
  def test_a_file_nothing_loads_misses_all_its_branches_and_methods
    skip unless RUBY_ENGINE == 'ruby'

    in_project('lib/idle.rb' => "abort 'ran'\ndef idle(it) = it ? 1 : 2\n") do |run|
      result = run.call("#{START} SimpleCov.start { enable_coverage :branch, :method; cover 'lib/*.rb' }")

      idle = result.json['coverage'].fetch('lib/idle.rb')

      assert_equal [0, 0], idle['lines']
      assert_equal [%w[then else], [0, 0]], idle['branches'].map { |arm| arm.values_at('type', 'coverage') }.transpose
      assert_equal(['Object#idle'], idle['methods'].map { |method| method['name'] })
    end
  end

  def test_directives_leave_out_lines_and_branches
    source = "# simplecov:disable line because\nputs 1\n# simplecov:enable\n" \
             "puts(2) if ENV['NO'] # simplecov:disable branch\ntext = '# simplecov:disable'\nputs text\n"
    in_project('lib/marked.rb' => source) do |run|
      result = run.call("#{START} SimpleCov.start { enable_coverage :branch }; require 'marked'")

      marked = result.json['coverage'].fetch('lib/marked.rb')

      assert_equal ['ignored', 'ignored', 'ignored', 1, 1, 1], marked['lines']
      next if RUBY_ENGINE == 'truffleruby'

      assert_equal(%w[ignored ignored], marked['branches'].map { |arm| arm['coverage'] })
    end
  end

  def test_test_files_are_left_out
    in_project('test/a_test.rb' => 'puts 1') do |run|
      result = run.call("#{START} SimpleCov.start; require 'calculator'; load 'test/a_test.rb'")

      assert_equal %w[lib/calculator.rb], result.json['coverage'].keys
    end
  end

  # A maximum fails the run as a minimum does, with a status of its own.
  def test_more_coverage_than_expected_fails_the_run
    in_project do |run|
      result = run.call("#{START} SimpleCov.start { expected_coverage 40 }; require 'calculator'")

      assert_equal 4, result.status.exitstatus
      assert_includes result.err, 'Line coverage (42.85%) is above the expected maximum coverage (40.00%).'
    end
  end

  def test_a_baseline_holds_each_file_to_its_own_floor
    in_project do |run|
      run.call("#{START} SimpleCov.start { formats :baseline }; require 'calculator'; Calculator.new.sign(1)")
      worse = run.call("#{START} SimpleCov.start; require 'calculator'")

      assert_equal 2, worse.status.exitstatus
      assert_includes worse.err, 'dropped below its baseline floor (71.42%) in lib/calculator.rb ' \
                                 '(4 uncovered lines, 2 allowed).'
      assert_equal({ 'expected' => 71.42, 'actual' => 42.85, 'actual_missed' => 4, 'allowed_missed' => 2 },
                   worse.json.dig('errors', 'baseline', 'lib/calculator.rb', 'lines'))
    end
  end

  # simplecov 1.3.2 does the same: what this run did not report has no floor any more, be it deleted, not
  # loaded or left out by a filter.
  def test_a_baseline_drops_the_floors_of_files_the_report_does_not_have
    names = %w[calculator deleted filtered idle]
    baseline = names.map { |name| "lib/#{name}.rb: 10\n" }.join
    files = { '.simplecov_baseline.yml' => baseline, 'lib/filtered.rb' => 'puts 1', 'lib/idle.rb' => 'puts 2' }
    in_project(files) do |run|
      result = run.call("#{START} SimpleCov.start { formats :baseline; skip 'filtered' }; " \
                        "require 'calculator'; require 'filtered'")

      assert_includes result.err, 'Coverage baseline ratcheted to .simplecov_baseline.yml (1 tightened, 3 pruned)'
      assert_equal %w[lib/calculator.rb], YAML.load_file("#{result.dir}/.simplecov_baseline.yml").keys
    end
  end

  def test_a_worker_of_another_runner_leaves_the_report_to_the_first
    in_project do |run|
      code = "RSpec = Module.new; require 'simplecov'; SimpleCov.start; require 'calculator'"
      workers = { 'PARALLEL_TEST_GROUPS' => '2', 'SIMPLECOV_RUN_ID' => 'run' }
      second = run.call("#{code}; Calculator.new.sign(-1)", workers.merge('TEST_ENV_NUMBER' => '2'))
      first = run.call("#{code}; Calculator.new.sign(1)", workers.merge('TEST_ENV_NUMBER' => ''))

      assert_equal '', second.err
      assert_includes first.err, 'generated for RSpec (1/2), RSpec (2/2) to coverage/index.html' \
                                 "\nLine coverage: 6 / 7"
    end
  end

  # Rake loads .simplecov, then runs the tests in a process that reports for real.
  def test_a_process_that_ran_nothing_leaves_a_newer_report_alone
    in_project do |run|
      result = run.call("#{START} SimpleCov.start; sleep 0.01; FileUtils.mkdir_p('coverage'); " \
                        "File.write('coverage/.last_run.json', '{}')")

      assert_includes result.err, 'Skipping SimpleCov report'
      refute_path_exists "#{result.dir}/coverage/index.html"
    end
  end

  def test_children_made_with_process_fork
    skip unless Process.respond_to?(:fork) && RUBY_ENGINE == 'ruby'

    in_project do |run|
      result = run.call(<<~RUBY)
        #{START}
        SimpleCov.start { merge_subprocesses true }
        require 'calculator'
        Process.wait(Process.fork { Calculator.new.sign(-1) })
        child = Process.fork
        Calculator.new.sign(1) && exit unless child
        Process.wait(child)
      RUBY

      assert_includes result.err, 'Line coverage: 6 / 7'
      assert_equal ['suite', 'suite (subprocess: 1)', 'suite (subprocess: 2)'], result.resultset.keys.sort
    end
  end

  def test_no_file_of_the_upstream_gems_is_loaded
    in_project do |run|
      paths = Dir["#{LIB}/compat/simplecov{*.rb,/**/*.rb}"].map { |path| path.delete_prefix("#{LIB}/compat/") }
      result = run.call(<<~RUBY)
        #{paths.inspect}.each { |path| require path }
        SimpleCov.start { command_name 'suite'; formatter SimpleCov::Formatter::JSONFormatter }
        require 'calculator'
        puts $LOADED_FEATURES.grep(/simplecov|docile/).reject { |path| path.start_with?(#{LIB.inspect}) }
      RUBY

      assert_equal '', result.out
      assert_equal(%w[JSON Line], result.err.lines.map { |line| line[0, 4] })
    end
  end
end
