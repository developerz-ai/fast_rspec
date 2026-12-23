# frozen_string_literal: true

require 'stringio'

module RSpec
  module Core
    module Parallel
      # Stands in for $stdout or $stderr while threads run examples: each thread writes to a
      # buffer of its own. What child processes print cannot be told apart and appears at once.
      class ThreadOutput < OutputWrapper
        # A buffer has these methods too, but no descriptor.
        DESCRIPTOR = %i[fileno to_i to_io].freeze

        def self.install
          originals = [$stdout, $stderr]
          routers = { out: new(:fast_rspec_stdout, $stdout), err: new(:fast_rspec_stderr, $stderr) }
          $stdout, $stderr = routers.values
          yield routers
        ensure
          $stdout, $stderr = originals
        end

        def initialize(variable, stream)
          super(stream)
          @variable = variable
        end

        def output = buffer || super

        def respond_to?(name, include_private = false) # rubocop:disable Style/OptionalBooleanParameter -- Ruby's signature
          receiver_of(name).respond_to?(name, include_private)
        end

        def respond_to_missing?(name, include_private = false) = respond_to?(name, include_private)

        def method_missing(name, ...) = receiver_of(name).public_send(name, ...)

        def initialize_copy(_original)
          super
          @output = @output.clone
          @buffer = buffer
        end

        # Tests do this to see what child processes print, which is the stream's business. The thread's own
        # output goes there too, until the stream is reopened with a copy made before.
        def reopen(target, *)
          copy = target if ThreadOutput === target
          @output.reopen(copy ? copy.stream : target, *)
          self.buffer = copy&.buffer_then
          self
        end

        def capture
          self.buffer = StringIO.new(+'', 'w')
          yield
        ensure
          self.buffer = nil
        end

        # What the thread has printed since the last call, or nil.
        def take
          return if buffer.nil? || buffer.string.empty?

          buffer.string.dup.tap do
            buffer.truncate(0)
            buffer.rewind
          end
        end

        protected

        def stream = @output
        def buffer_then = @buffer

        private

        # The stream itself for what only a stream can do: `ioctl`, or be handed to a child process.
        def receiver_of(name)
          DESCRIPTOR.include?(name) || !output.respond_to?(name) ? @output : output
        end

        def buffer = Thread.current.thread_variable_get(@variable)

        def buffer=(value)
          Thread.current.thread_variable_set(@variable, value)
        end
      end

      # The two routers, used like CapturedOutput.
      class CapturedThreadOutput
        def initialize(routers)
          @routers = routers
        end

        def during(&) = @routers[:out].capture { @routers[:err].capture(&) }

        def take
          @routers.each do |name, router|
            text = router.take
            yield name, text if text
          end
        end
      end
    end
  end
end
