# frozen_string_literal: true

require 'fast_rspec/rspec/matchers/built_in/count_expectation'
require 'fast_rspec/rspec/support/method_signature_verifier'

module RSpec
  module Matchers
    module BuiltIn
      # What `expect { |b| ... }` receives. Passed on as a block, it records the yields.
      class YieldProbe
        attr_accessor :num_yields, :yielded_args

        # The callback sees the arguments at the time of the yield; they may be mutated later.
        def self.probe(block, &)
          new(block, &).tap { |probe| probe.probe if probe.has_block? }
        end

        def initialize(block, &callback)
          @block = block
          @callback = callback
          @used = false
          self.num_yields = 0
          self.yielded_args = []
        end

        def has_block? = Proc === @block

        def probe
          assert_valid_expect_block!
          @block.call(self)
          assert_used!
          self
        end

        def to_proc
          @used = true
          # Locals, because the method under test may `instance_exec` the block.
          probe = self
          callback = @callback
          proc do |*args|
            probe.num_yields += 1
            probe.yielded_args << args
            callback&.call(*args)
            nil # a probe has no meaningful value to return
          end
        end

        def single_yield_args = yielded_args.first

        def yielded_once?(matcher_name)
          return num_yields == 1 if num_yields < 2

          raise "The #{matcher_name} matcher is not designed to be used with a " \
                'method that yields multiple times. Use the yield_successive_args ' \
                'matcher for that case.'
        end

        private

        def assert_used!
          return if @used

          raise 'You must pass the argument yielded to your expect block on ' \
                'to the method-under-test as a block. It acts as a probe that ' \
                'allows the matcher to detect whether or not the method-under-test ' \
                'yields, and, if so, how many times, and what the yielded arguments ' \
                'are.'
        end

        def assert_valid_expect_block!
          signature = Support::BlockSignature.new(@block)
          return if Support::StrictSignatureVerifier.new(signature, [self]).valid?

          raise 'Your expect block must accept an argument to be used with this ' \
                'matcher. Pass the argument as a block on to the method you are testing.'
        end
      end

      # Subclasses set @probe in `matches?`.
      class YieldMatcher < BaseMatcher
        include BlockExpectation

        def does_not_match?(block) = !matches?(block) && @probe.has_block?

        private

        def described_args = @expected.map { |arg| description_of(arg) }.join(', ')
      end
      private_constant :YieldMatcher

      class YieldControl < YieldMatcher
        include CountExpectation

        def matches?(block)
          @probe = YieldProbe.probe(block)
          @probe.has_block? && expected_count_matches?(@probe.num_yields)
        end

        def failure_message = "expected given block to yield control#{failure_reason}"
        def failure_message_when_negated = "expected given block not to yield control#{failure_reason}"

        private

        def failure_reason
          return ' but was not a block' unless @probe.has_block?
          return "#{count_expectation_description} but did not yield" if @probe.num_yields.zero?

          count_failure_reason('yielded')
        end
      end

      class YieldWithNoArgs < YieldMatcher
        def matches?(block)
          @probe = YieldProbe.probe(block)
          @probe.has_block? && @probe.yielded_once?(:yield_with_no_args) && @probe.single_yield_args.empty?
        end

        def failure_message
          reason = if !@probe.has_block? then 'was not a block'
                   elsif @probe.num_yields.zero? then 'did not yield'
                   else "yielded with arguments: #{description_of(@probe.single_yield_args)}"
                   end
          "expected given block to yield with no arguments, but #{reason}"
        end

        def failure_message_when_negated
          reason = @probe.has_block? ? 'did' : 'was not a block'
          "expected given block not to yield with no arguments, but #{reason}"
        end
      end

      class YieldWithArgs < YieldMatcher
        def initialize(*args)
          super(args)
        end

        def matches?(block)
          @args_matched = true
          @probe = YieldProbe.new(block) do
            @actual = @probe.single_yield_args
            @actual_text = actual_formatted
            @args_matched &&= args_match?
          end
          @probe.has_block? && @probe.probe.yielded_once?(:yield_with_args) && @args_matched
        end

        def failure_message
          reason = if !@probe.has_block? then 'was not a block'
                   elsif @probe.num_yields.zero? then 'did not yield'
                   elsif @expected.empty? then 'yielded with no arguments'
                   else
                     'yielded with unexpected arguments' \
                       "\nexpected: #{surface_descriptions_in(@expected).inspect}\n     got: #{@actual_text}"
                   end
          "expected given block to yield with arguments, but #{reason}"
        end

        def failure_message_when_negated
          reason = if !@probe.has_block? then 'was not a block'
                   elsif @args_matched && !@expected.empty?
                     'yielded with expected arguments' \
                       "\nexpected not: #{surface_descriptions_in(@expected).inspect}\n         got: #{@actual_text}"
                   else
                     'did'
                   end
          "expected given block not to yield with arguments, but #{reason}"
        end

        def description = "yield with args#{"(#{described_args})" unless @expected.empty?}"

        private

        # Without expected arguments, any will do.
        def args_match? = @expected.empty? ? !@actual.empty? : values_match?(@expected, @actual)
      end

      class YieldSuccessiveArgs < YieldMatcher
        def initialize(*args)
          super(args)
        end

        def matches?(block)
          @actual = []
          @actual_texts = []
          matched = true
          @probe = YieldProbe.probe(block) do |*args|
            value = args.size == 1 ? args.first : args
            matched &&= values_match?(@expected[@actual.size], value)
            @actual_texts << description_of(value)
            @actual << value
          end
          @probe.has_block? && matched && @actual.size == @expected.size
        end

        def failure_message
          "expected given block to yield successively with arguments, but #{reason('unexpected', 'expected', 'got')}"
        end

        def failure_message_when_negated
          'expected given block not to yield successively with arguments, ' \
            "but #{reason('expected', 'expected not', '    got')}"
        end

        def description = "yield successive args(#{described_args})"

        private

        def reason(kind, expected_label, actual_label)
          return 'was not a block' unless @probe.has_block?

          "yielded with #{kind} arguments" \
            "\n#{expected_label}: #{surface_descriptions_in(@expected).inspect}" \
            "\n     #{actual_label}: [#{@actual_texts.join(', ')}]"
        end
      end
    end
  end
end
