# frozen_string_literal: true

require 'test_helper'
require 'json'
require 'open3'
require 'tmpdir'

# From a run of each framework to what the report says about it.
class ReportRunsTest < Minitest::Test
  EXE = File.expand_path('../../../../exe', __dir__)

  # Fails the first time, and passes from then on. As both of the first run fail, one of them has the other beside it.
  FLAKY = "raise(Errno::EEXIST, 'x') if File.write('tmp/seen', '.', mode: 'a') && File.size('tmp/seen') == 1"

  SPECS = {
    'a_spec.rb' => "RSpec.describe('A') { it('adds') { expect(1 + 1).to eq 3 }; it('passes') {} }",
    'b_spec.rb' => "RSpec.describe('B') { it('writes') { #{FLAKY} } }"
  }.freeze
  # On threads others run alone.
  TESTS = {
    'a_test.rb' => "class ATest < Minitest::Test; parallelize_me!\n  def test_adds = assert_equal(3, 1 + 1)\nend",
    'b_test.rb' => "class BTest < Minitest::Test; parallelize_me!\n  def test_writes = (#{FLAKY})\nend"
  }.freeze

  # The suites of the report after a run of these files.
  def report_after(directory, files, workers:)
    Dir.mktmpdir do |root|
      %W[#{directory} tmp].each { |name| Dir.mkdir(File.join(root, name)) }
      files.each { |name, code| File.write(File.join(root, directory, name), code) }
      environment = { 'FAST_RSPEC_WORKERS' => workers.to_s, 'BUNDLE_GEMFILE' => nil }
      command = [environment, RbConfig.ruby, "#{EXE}/fast_rspec"]
      Open3.capture2e(*command, chdir: root)
      yield JSON.parse(Open3.capture2(*command, 'report', '--json', chdir: root).first, symbolize_names: true)[:suites]
    end
  end

  def test_rspec
    report_after('spec', SPECS, workers: 2) do |(suite)|
      assert_equal([{ name: 'A adds', file: 'spec/a_spec.rb', line: 1, message: "expected: 3\n     got: 2",
                      run: "fast_rspec './spec/a_spec.rb[1:1]'" }],
                   suite[:failed].map { |test| test.merge(message: test[:message][/\A.*\n.*/]) })
      clash = suite[:clashes].first

      assert_equal ['spec/b_spec.rb', 1, 'file'], clash.values_at(:file, :beside, :cause)
      assert_includes clash[:failure], 'B writes: Errno::EEXIST: File exists - x'
    end
  end

  def test_minitest
    report_after('test', TESTS, workers: 2) do |(suite)|
      assert_equal([{ name: 'ATest#test_adds', file: 'test/a_test.rb', line: 2, message: "Expected: 3\n  Actual: 2",
                      run: 'fast_rspec test/a_test.rb -n test_adds' }], suite[:failed])
      assert_equal ['BTest', 'test/b_test.rb', 'file'], suite[:clashes].first.values_at(:name, :file, :cause)
    end
  end

  # There is no log then.
  def test_a_run_with_a_single_worker_and_an_error_outside_of_all_tests
    report_after('spec', { 'a_spec.rb' => "raise 'no'" }, workers: 1) do |(suite)|
      assert_equal [1, 0], suite.values_at(:failures, :tests)
      assert_includes suite[:failed].first[:message], 'An error occurred while loading ./spec/a_spec.rb'
    end
  end
end
