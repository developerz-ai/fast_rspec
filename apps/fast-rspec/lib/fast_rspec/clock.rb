# frozen_string_literal: true

module FastRspec
  # The time and a pause that no test can change. Many stub Process.clock_gettime or `sleep`, and so does Timecop, while
  # we wait in a signal handler, time them or look after threads. What they replace is the method that a module has for
  # itself, or one that comes before Kernel's. The one for objects to inherit stays, whoever was loaded first.
  module Clock
    TIME = Process.instance_method(:clock_gettime)
    PAUSE = Kernel.instance_method(:sleep)
    private_constant :TIME, :PAUSE

    # Seconds from some point in the past.
    def self.now = TIME.bind_call(Process, Process::CLOCK_MONOTONIC)

    def self.sleep(seconds) = PAUSE.bind_call(self, seconds)
  end
end
