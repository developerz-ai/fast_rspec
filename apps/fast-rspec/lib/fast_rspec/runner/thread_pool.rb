# frozen_string_literal: true

module FastRspec
  module Runner
    # JRuby and TruffleRuby's pool: no GVL, so threads use every core, and one warm JIT serves
    # all of them. Units that touch process-global state run on the calling thread, one at a
    # time, once the worker threads are gone: such code tends to expect the main thread too.
    class ThreadPool
      attr_reader :size

      def initialize(size)
        @size = size
      end

      def run(driver, scheduler)
        Autoloads.settle! if Autoloads.needed?
        exclusive, shared = scheduler.order.partition { |index| driver.exclusive?(driver.units[index]) }
        ThreadCrew.new(size, driver, scheduler).run(shared, exclusive)
      end
    end
  end
end
