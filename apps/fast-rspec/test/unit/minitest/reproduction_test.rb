# frozen_string_literal: true

require_relative 'support/runs'

# The command that a parallel run prints for a failure that may be due to tests beside it.
class MinitestReproductionTest < Minitest::Test
  include MinitestRuns::Assertions

  FAILING = <<~RUBY
    ORDER = []
    8.times do |number|
      Object.const_set("Leak\#{number}", Class.new(Minitest::Test) do
        define_method(:test_order) { ORDER << number }
      end)
    end
    class VictimTest < Minitest::Test
      def test_fails = flunk("after \#{ORDER.join(',')}")
    end
  RUBY
  # Whatever failed may then owe it to the tests beside it, so the run says how to find out.
  FIRST_COUNTS = { 'FAST_RSPEC_CONFIRM' => '0' }.freeze

  def test_only_a_failure_beside_others_prints_how_to_repeat_it # rubocop:disable Minitest/MultipleAssertions
    serial = MinitestRuns.suite(FAILING, '--seed', '5')
    lines = MinitestRuns.suite(FAILING, '--seed', '5', workers: 2, env: FIRST_COUNTS).out.lines

    refute_includes serial.out, 'Reproduce'

    assert_equal 1, lines.grep(/^Reproduce: /).size
    assert lines.last.start_with?('Reproduce: ')
    assert_includes lines.last, 'SEED=5'
    assert_match(/ If it passes, tests in other workers were involved\. /, lines[-2])
  end

  # As here: test_helper clears RUBYOPT, which would load Bundler in each process that a test starts.
  def test_a_bundled_run_is_repeated_in_the_bundle_whatever_became_of_rubyopt
    env = { 'BUNDLE_GEMFILE' => 'Gemfile', **FIRST_COUNTS }
    bundled, plain = ['module Bundler; end', ''].map do |code|
      MinitestRuns.suite("#{code}\n#{FAILING}", workers: 2, env: env)
    end

    assert_match(/^Reproduce: .* bundle exec /, bundled.out)
    refute_includes plain.out, 'bundle exec'
  end

  # Two classes with one file between them: only one can have it at a time.
  def test_a_failure_that_needs_its_neighbours_says_so_when_repeated
    skip 'threads run these classes one after the other' unless Process.respond_to?(:fork)

    code = <<~RUBY
      module Tests
        def test_file
          File.open('shared', File::CREAT | File::EXCL).close
          sleep 1
          File.delete('shared')
          pass
        end
      end
      class A < Minitest::Test; include Tests; end
      class B < Minitest::Test; include Tests; end
    RUBY
    first = MinitestRuns.suite(code, workers: 2, env: FIRST_COUNTS)
    sequence = first.out[/FAST_RSPEC_SEQUENCE='?([^' ]+)/, 1]
    again = MinitestRuns.suite(code, workers: 2, env: { 'FAST_RSPEC_SEQUENCE' => sequence })

    assert_equal '2 runs, 1 assertions, 0 failures, 1 errors, 0 skips', first.totals
    assert_passed again
    assert_match(/\APassed without the other workers: /, again.out.lines.last)
  end

  # The victim's message holds the numbers of the classes its worker ran before it.
  def test_the_printed_sequence_repeats_what_the_worker_ran
    first = MinitestRuns.suite(FAILING, '--seed', '5', workers: 2, env: FIRST_COUNTS)
    sequence = first.out[/FAST_RSPEC_SEQUENCE='?([^' ]+)/, 1]
    again = MinitestRuns.suite(FAILING, '--seed', '5', workers: 2, env: { 'FAST_RSPEC_SEQUENCE' => sequence })

    assert_equal first.out[/^after.*/], again.out[/^after.*/]
    assert_equal sequence.split('|').size, again.totals.to_i
    refute_includes again.out, 'Reproduce'
  end
end
