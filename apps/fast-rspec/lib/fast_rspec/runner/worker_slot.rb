# frozen_string_literal: true

module FastRspec
  module Runner
    # What the parent knows of a worker process.
    #
    # `backlog` is what the worker has been given and not answered yet, the unit it runs first.
    # `since` is when that one began, or the worker was started, and `said` the number of messages about
    # that. `last` is the last unit it was given, and `left` says that its exit handlers have all run.
    # `excused` is one that could not be set up, while others were.
    WorkerSlot = Struct.new(:id, :pid, :wire, :backlog, :since, :history, :last, :state, :status, :said, :answers,
                            :left, :excused) do
      def staying? = state != :leaving && state != :gone
      def ended? = self.status ||= Process.wait2(pid, Process::WNOHANG)&.last
      def place = "worker #{id} (process #{pid})"
    end
  end
end
