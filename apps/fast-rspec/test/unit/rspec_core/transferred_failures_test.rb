# frozen_string_literal: true

require 'test_helper'
require_relative 'support/command'
require_relative 'support/pools'

# What a formatter of somebody else's finds in the exceptions of examples that ran in another process.
class RSpecCoreTransferredFailuresTest < Minitest::Test
  include RSpecCore::Command
  include RSpecCore::Pools

  FORMATTER = <<~RUBY
    class Asks
      RSpec::Core::Formatters.register self, :example_failed
      READERS = { NoMethodError => %i[name receiver], KeyError => %i[key], Errno::ENOENT => %i[errno] }
      def initialize(output) = @output = output
      def example_failed(notification)
        error = notification.example.execution_result.exception
        [error, error.dup].each do |e|
          known = READERS.fetch(e.class, []).map { |reader| e.public_send(reader) }
          @output.puts [e.to_s, e.detailed_message(highlight: false), e.inspect, known].inspect
        end
      end
    end
  RUBY

  def test_they_say_what_they_say_in_one_process
    skip unless POOLS.include?('fork')

    spec = <<~RUBY
      class Terse < StandardError; def message = 'more than by to_s'; end
      {
        aggregate: proc { aggregate_failures { expect(1).to eq 2; expect(3).to eq 4 } },
        key: proc { ENV.fetch('NOT_THERE') },
        name: proc { nil.nothing },
        code: proc { File.read('/not/there') },
        own: proc { raise Terse }
      }.each { |name, example| RSpec.describe(name) { it('a', &example) } }
    RUBY
    serial, parallel = [{}, workers('fork')].map { |env| told_of(spec, env: env) }

    assert_includes serial, '["RSpec::Expectations::MultipleExpectationsNotMetError", "Got 2 failures'
    assert_includes serial, '[:nothing, nil]'
    assert_equal serial, parallel
  end

  # As ActionView::Template::Error does, which any view may raise. What it was made for stays in the worker.
  def test_one_that_asks_another_for_its_backtrace
    skip unless POOLS.include?('fork')

    spec = <<~RUBY
      class Wraps < StandardError
        def initialize = super('wrapped').then { @origin = $! }
        def backtrace = @origin.backtrace
        def backtrace_locations = @origin.backtrace_locations
      end
      RSpec.describe('a') { it('b') { begin; nil.nothing; rescue NoMethodError; raise Wraps; end } }
      RSpec.describe('c') { it('d') {} }
    RUBY
    serial, parallel = [{}, workers('fork')].map { |env| run_spec(spec, env: env).normalized }

    assert_match(/Wraps:\n +wrapped\n +# .*a_spec\.rb:6/, serial)
    assert_equal serial, parallel
  end

  # A BasicObject cannot be asked what it is, and an object with a method of its own cannot be sent.
  def test_the_receiver_of_an_unknown_message_may_be_anything
    skip unless POOLS.include?('fork')

    spec = <<~RUBY
      Asks::READERS.clear
      class Bare < BasicObject; end
      #{groups("it('a') { Bare.new.nothing }; it('b') { s = +'s'; def s.own = 1; s.nothing }")}
    RUBY
    out = told_of(spec, env: workers('fork'))

    assert_match(/nothing.* for .*Bare.*\(NoMethodError\)/, out)
    assert_match(/nothing.* for .*String.*\(NoMethodError\)/, out)
  end

  private

  def told_of(spec, env:) = run_spec(FORMATTER + spec, '-f', 'Asks', '-r', './a_spec', env: env).out
end
