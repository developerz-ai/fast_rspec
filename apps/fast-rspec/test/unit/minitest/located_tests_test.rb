# frozen_string_literal: true

require_relative 'support/runs'

# `minitest FILE:LINE`, compared with what minitest 6.1.0 prints.
class MinitestLocatedTestsTest < Minitest::Test
  parallelize_me! # each test runs its code in a process of its own

  COMMAND = File.expand_path('../../../exe/minitest', __dir__)
  SUITE = <<~RUBY
    class Lines < Minitest::Test
      def test_zoe = pass
      def test_bob
        pass
      end
      def test_amy = pass
    end
  RUBY

  def test_tests_are_named_in_the_order_of_their_lines
    out, status = minitest('lines_test.rb:2-4')

    assert_equal 0, status
    assert_includes out, '-n "/Lines#(?:test_zoe|test_bob)/"'
  end

  def test_lines_without_a_test_are_answered_with_the_nearest
    assert_equal [<<~TEXT, 1], minitest('lines_test.rb:9', own_process: true) # as it ends with `exit!`

      ERROR: test(s) not found at:
        lines_test.rb:9

      Did you mean?

        lines_test.rb:6-6              (dist=-3) (test_amy)
        lines_test.rb:3-5              (dist=-6) (test_bob)

    TEXT
  end

  def test_no_test_is_between_lines_the_wrong_way_round
    out, status = minitest('lines_test.rb:5-3', own_process: true)

    assert_equal 1, status
    assert_includes out, "test(s) not found at:\n  lines_test.rb:5..3\n"
  end

  private

  def minitest(*, **)
    Dir.mktmpdir do |dir|
      File.write("#{dir}/lines_test.rb", SUITE)
      env = { 'FAST_RSPEC_WORKERS' => '1', **MinitestRuns::UNBUNDLED }
      out, _err, status = RubyCommand.capture(env, COMMAND, *, chdir: dir, **)
      [out, status.exitstatus]
    end
  end
end
