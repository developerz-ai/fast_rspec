# frozen_string_literal: true

require 'rbconfig'

module FastRspec
  class Watch
    # `fast_rspec` once more, in a process of its own.
    #
    # It has a process group of its own, too. Ctrl-C reaches every process in ours, and so do the signals of `timeout`:
    # the run would get them from us as well, and the second one has it stop at once.
    class Run
      # Ruby and the bundle are there already in a copy of this process. If the bundle is another by now it has to be
      # a `fresh` one, which takes twice as long until the tests are chosen.
      def initialize(args, fresh: false)
        @pid = fresh ? spawn(args) : fork(args)
      end

      def over? = !(@status ||= Process.wait2(@pid, Process::WNOHANG)&.last).nil?

      def interrupt
        @interrupted = true
        signal('INT')
      end

      # Returns whether that is news to it.
      def stop_soon
        return false if stopping?

        @stopping = true
        signal('TERM')
        true
      end

      def stopping? = @stopping || @interrupted || false

      # And what it has started. The workers have 3 seconds for that, see Runner::Supervisor.
      def stop
        return if @status

        signal('TERM') unless @stopping
        @status = Process.wait2(@pid).last
      end

      def outcome
        return 'interrupted' if @interrupted
        return 'passed' if @status.success?

        @status.exited? ? "failed with status #{@status.exitstatus}" : "ended by SIG#{Signal.signame(@status.termsig)}"
      end

      private

      def spawn(args) = Process.spawn(RbConfig.ruby, $PROGRAM_NAME, *args, pgroup: true, in: File::NULL)

      def fork(args)
        Process.fork do
          Process.setpgid(0, 0)
          trap('INT', 'DEFAULT')
          Runner::NoTerminal.install($stdin) if $stdin.tty?
          exit CLI.new(args).run
        end
      end

      def signal(name)
        Process.kill(name, @pid) unless @status
      rescue Errno::ESRCH
        nil # we have just waited for it
      end
    end
  end
end
