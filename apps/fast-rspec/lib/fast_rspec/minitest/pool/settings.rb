# frozen_string_literal: true

module FastRspec
  module MinitestPool
    class << self
      # Set by minitest/parallel_fork, which promises its users that a class is never split over
      # processes, and that they learn of dead ones.
      attr_accessor :whole_classes, :fail_fast, :on_crash

      # Called for the number of workers, unless FastRspec was told one.
      attr_accessor :worker_count

      def configuration
        config = FastRspec.configuration
        return config if config.workers_forced?

        # MT_CPU is minitest's own way to say how parallel a run may be.
        count = worker_count&.call || ENV.fetch('MT_CPU', nil)
        count ? config.dup.tap { |copy| copy.workers = count } : config
      end
    end
  end
end
