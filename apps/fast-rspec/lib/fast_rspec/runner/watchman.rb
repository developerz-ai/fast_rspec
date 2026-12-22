# frozen_string_literal: true

module FastRspec
  module Runner
    # Keeps an eye on the units that threads run, the calling thread's included, from a thread of its
    # own.
    class Watchman
      # Seconds from one look to the next.
      INTERVAL = 1

      # `said` counts the messages about it.
      Watch = Struct.new(:index, :place, :since, :thread, :said)

      def initialize(driver, scheduler)
        @driver = driver
        @lookout = Lookout.new(driver, scheduler)
        @watches = {}.compare_by_identity
        @lock = Mutex.new
      end

      def start
        @thread = Thread.new do
          loop do
            sleep INTERVAL
            overdue.each { |watch| tell(watch) }
          end
        end
      end

      def stop = @thread&.kill&.join

      # The unit is what the current thread does in the block.
      def during(index, worker_id)
        watch = Watch.new(index, "worker #{worker_id}", clock, Thread.current, 0)
        @lock.synchronize { @watches[watch] = true }
        yield
      ensure
        @lock.synchronize { @watches.delete(watch) }
      end

      private

      def overdue
        watches = @lock.synchronize { @watches.keys }
        watches.select { |watch| clock - watch.since >= @lookout.due(watch.index, watch.said) }
      end

      # To STDERR, as $stderr may be what the test looks at, or where its output is held back.
      def tell(watch)
        watch.said += 1
        test = @driver.test_on(watch.thread)
        stream = STDERR # rubocop:disable Style/GlobalStdStream
        return @lookout.mention(watch.index, clock - watch.since, watch.place, test, stream) if watch.said == 1

        @lookout.trace(watch.index, watch.place, test, watch.thread.backtrace, stream)
      end

      def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end
end
