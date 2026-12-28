# frozen_string_literal: true

module FastRspec
  module Runner
    # What a limit on processes leaves: `ulimit -u`, or that of a container. Linux counts threads as well.
    module Room
      # The process of a worker and the thread that Ruby adds to it.
      WORKER = 2

      # That and a program and a thread which a test starts. If all workers together had less, their tests would wait
      # for each other, for good.
      SHARE = 4

      class << self
        # For how many of so many workers there is room. Where no limit is near, that takes a look at a few files.
        def workers(wanted)
          tasks = wanted * SHARE
          Machine.new.tasks?(tasks) ? wanted : count(tasks) / SHARE
        end

        # `fork` does not say that there is none: Ruby tries again every second, for good.
        def check
          raise Errno::EAGAIN, 'a limit on processes and threads' if count(WORKER) < WORKER
        end

        # How many of so many processes or threads can be started. A thread for which there is no room raises at once.
        # None of them is left when this returns, but for those that Ruby keeps. Ruby 3.3 would not get that far: after
        # a thread that the system refuses, the whole process stands still. There the tasks are counted instead.
        def count(wanted)
          return Machine.new.tasks_left.clamp(0, wanted) if RUBY_VERSION.start_with?('3.3.')

          in_vain = kept
          room = start(wanted + in_vain) - in_vain
          return room if room == wanted || in_vain.zero?

          20.times { kept.zero? ? break : Clock.sleep(0.2) } # they take the room themselves
          start(wanted)
        end

        private

        # Returns how many it was.
        def start(threads)
          gate = Thread::Queue.new
          started = []
          threads.times { started << Thread.new { gate.pop } }
          threads
        rescue ThreadError
          started.size
        ensure
          gate.close
          started.each(&:join)
        end

        # Ruby 3.2 keeps threads that have ended for 3 s. One that takes the place of such a thread says nothing.
        def kept
          return 0 if RUBY_VERSION >= '3.3'

          Dir.children('/proc/self/task').size - Thread.list.size
        rescue SystemCallError
          0 # not Linux
        end
      end
    end
  end
end
