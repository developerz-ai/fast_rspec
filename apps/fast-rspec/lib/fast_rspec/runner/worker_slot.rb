# frozen_string_literal: true

require 'io/wait'

module FastRspec
  module Runner
    # In place of the status of a worker that somebody else has waited for. Some suites do so for every child process,
    # in a handler for SIGCHLD or a thread. What we know then is only what the worker itself has told us.
    module Unseen
      class << self
        def success? = true
        def termsig = nil
        def exitstatus = nil
        def to_s = 'only the suite knows how, as it waits for all child processes itself'
      end
    end

    # What the parent knows of a worker process.
    #
    # `backlog` is what the worker has been given and not answered yet, the unit it runs first.
    # `since` is when that one began, or the worker was started, and `said` the number of messages about
    # that. `last` is the last unit it was given, and `left` says that its exit handlers have all run.
    # `excused` is one that could not be set up, while others were. One whose state is `:resting` has nothing left to
    # run, and has not been told to leave.
    WorkerSlot = Struct.new(:id, :pid, :wire, :backlog, :since, :history, :last, :state, :status, :said, :answers,
                            :left, :excused) do
      def staying? = !resting? && !going?
      def resting? = state == :resting
      def going? = %i[leaving gone].include?(state)
      def ended? = reap(Process::WNOHANG)
      def place = "worker #{id} (process #{pid})"

      # Its status, once it has ended.
      def reap(flags = 0)
        self.status ||= Process.wait2(pid, flags)&.last
      rescue Errno::ECHILD
        self.status = Unseen
      end

      # Whether all its exit handlers have run, by what is still to be read once it has ended. That of a test may have
      # cut off the others, by `exit!` say.
      def got_through?
        while !left && wire.io.wait_readable(0) && (type, = wire.read_message { true })
          self.left = type == :left
        end
        left
      end
    end
  end
end
