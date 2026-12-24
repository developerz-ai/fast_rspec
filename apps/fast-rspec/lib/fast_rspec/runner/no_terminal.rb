# frozen_string_literal: true

module FastRspec
  module Runner
    # The standard input of a forked worker, if that was a terminal. Several workers cannot share a prompt and would
    # wait for ever, so there is nothing to read. A debugger then goes on at once, or ends the test, and somebody who
    # has just put in a `binding.irb` has to hear why.
    #
    # All of them (irb, debug, pry, byebug) ask first whether they are at a terminal, and that is where to say so. To
    # wrap the methods that start them would not do: most are not there before the call loads them, and they count the
    # frames between themselves and the line to stop at.
    module NoTerminal
      DEBUGGER = %r{/(?:irb|debug|byebug|pry)(?:/[^:]+)?\.rb\z}

      HINT = 'no prompt for a debugger here, as the workers of a parallel run would have to share the terminal. ' \
             'Run the test with FAST_RSPEC_WORKERS=1.'

      class << self
        def install(stdin)
          stdin.reopen(File::NULL)
          stdin.extend(self)
        end

        # Once for each worker, on the stream that a test cannot have replaced.
        def explain
          return if @explained || caller_locations(2).none? { |location| DEBUGGER.match?(location.path) }

          @explained = true
          Runner.interject(HINT, STDERR) # rubocop:disable Style/GlobalStdStream
        end
      end

      def tty?
        NoTerminal.explain
        super
      end

      def isatty = tty?
    end
  end
end
