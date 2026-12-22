# frozen_string_literal: true

require 'stringio'

module RSpec
  module Matchers
    module BuiltIn
      class Output < BaseMatcher
        include BlockExpectation

        def initialize(expected)
          super
          @actual = ''
          @block = nil
          @capturer = NoStream
        end

        def to_stdout = capture_with(StdoutCapturer)
        def to_stderr = capture_with(StderrCapturer)

        # Slower, but sees what subprocesses and C code write.
        def to_stdout_from_any_process = capture_with(DescriptorCapturer.new('stdout', $stdout))
        def to_stderr_from_any_process = capture_with(DescriptorCapturer.new('stderr', $stderr))

        def matches?(block)
          @block = block
          return false unless Proc === block

          @actual = @capturer.capture(block)
          expected ? values_match?(expected, @actual) : captured?
        end

        def does_not_match?(block) = !matches?(block) && Proc === block

        def failure_message
          reason = if !(Proc === @block) then 'was not a block'
                   elsif expected then "output #{actual_description}"
                   else 'did not'
                   end
          "expected block to #{description}, but #{reason}"
        end

        def failure_message_when_negated
          reason = Proc === @block ? "output #{actual_description}" : 'was not a block'
          "expected block to not #{description}, but #{reason}"
        end

        def description
          text = " #{description_of(expected)}" if expected
          "output#{text} to #{@capturer.name}"
        end

        def diffable? = true

        private

        def capture_with(capturer)
          @capturer = capturer
          self
        end

        def captured? = !@actual.empty?
        def actual_description = captured? ? actual_formatted : 'nothing'

        module NoStream
          def self.name = 'some stream'

          def self.capture(_block)
            raise 'You must chain `to_stdout` or `to_stderr` off of the `output(...)` matcher.'
          end
        end

        module StdoutCapturer
          def self.name = 'stdout'

          def self.capture(block)
            original = $stdout
            $stdout = captured = StringIO.new
            block.call
            captured.string
          ensure
            $stdout = original
          end
        end

        module StderrCapturer
          def self.name = 'stderr'

          def self.capture(block)
            original = $stderr
            $stderr = captured = StringIO.new
            block.call
            captured.string
          ensure
            $stderr = original
          end
        end

        DescriptorCapturer = Struct.new(:name, :stream) do
          def capture(block)
            require 'tempfile'
            original = stream.clone
            file = Tempfile.new(name)
            file.sync = true
            stream.reopen(file)
            block.call
            file.rewind
            file.read
          ensure
            stream.reopen(original) if original
            file&.close!
          end
        end

        private_constant :NoStream, :StdoutCapturer, :StderrCapturer, :DescriptorCapturer
      end
    end
  end
end
