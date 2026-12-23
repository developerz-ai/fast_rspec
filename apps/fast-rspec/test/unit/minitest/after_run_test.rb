# frozen_string_literal: true

require_relative 'support/runs'

# Blocks for the end of the run that are registered while it is under way. A helper that starts a server when it
# is first needed stops it this way.
class MinitestAfterRunTest < Minitest::Test
  include MinitestRuns::Assertions

  LATE = <<~'RUBY'
    PARENT = Process.pid
    Minitest.after_run { puts "end of the run: #{Process.pid == PARENT}" }
    module Helper
      def test_it
        3.times { |n| Minitest.after_run { puts "#{self.class}: block #{n} in #{Process.pid}" } }
        puts "\n#{self.class}: test in #{Process.pid}"
        sleep 0.2
      end
    end
    class A < Minitest::Test; include Helper; end
    class B < Minitest::Test; include Helper; end
  RUBY

  FORKED = Process.respond_to?(:fork) ? { 'processes' => [2, 'fork', 2] } : {}

  { 'a serial run' => [0, 'fork', 1], 'threads' => [2, 'thread', 1], **FORKED }
    .each do |name, (workers, pool, processes)|
    define_method(:"test_they_run_where_they_were_registered_#{name}") do
      run = MinitestRuns.suite(LATE, workers: workers, pool: pool)
      said = run.out.scan(/([AB]): (.+) in (\d+)$/).group_by(&:first)

      assert_passed run
      assert_equal processes, said.values.flatten(1).map(&:last).uniq.size, run.out
      said.each_value { |lines| assert_at_the_end(lines) }
      assert_equal ['end of the run: true'], run.out.scan(/^end of the run.*/)
    end
  end

  def test_one_that_fails_fails_the_run
    code = <<~RUBY
      class A < Minitest::Test; def test_a = Minitest.after_run { raise 'cleanup failed' }; end
      class B < Minitest::Test; def test_b = sleep(0.1); end
    RUBY
    [0, 2].each do |workers|
      run = MinitestRuns.suite(code, workers: workers)

      assert_failed run
      assert_equal 1, run.err.scan('cleanup failed').size
    end
  end

  private

  # In the process of the test, the last one first.
  def assert_at_the_end(lines)
    assert_equal(['test', 'block 2', 'block 1', 'block 0'], lines.map { |_, what, _| what })
    assert_equal 1, lines.map(&:last).uniq.size
  end
end
