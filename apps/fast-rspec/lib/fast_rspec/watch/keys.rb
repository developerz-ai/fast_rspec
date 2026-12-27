# frozen_string_literal: true

require 'io/wait'

module FastRspec
  class Watch
    # Single keys from the terminal, or none without one: for an AI agent, in a pipe or as a service.
    class Keys
      def initialize(input)
        @input = input
        return unless input.tty?

        require 'io/console'
        mode = input.console_mode
        input.raw!(intr: true) # Ctrl-C stays what it is
        @mode = mode
      rescue LoadError, SystemCallError
        nil # then without
      end

      def any? = !@mode.nil?

      # The next one, or nil after so many seconds.
      def wait(seconds)
        return Clock.sleep(seconds) && nil unless any?

        @input.read_nonblock(1) if @input.wait_readable(seconds)
      rescue IO::WaitReadable
        nil
      rescue EOFError, SystemCallError
        @mode = nil # the terminal is gone
      end

      def close
        @input.console_mode = @mode if any?
      rescue SystemCallError
        nil
      end
    end
  end
end
