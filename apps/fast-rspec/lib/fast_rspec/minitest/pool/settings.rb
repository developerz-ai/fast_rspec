# frozen_string_literal: true

module FastRspec
  module MinitestPool
    class << self
      # Set by minitest/parallel_fork, which promises its users that a class is never split over
      # processes, and that they learn of dead ones.
      attr_accessor :whole_classes, :fail_fast, :on_crash

      # Set for Rails' `parallelize`, which deals out the tests of every class one by one: a class may
      # be split however small it is. Set by `workers: 1`, too, which `Etc.nprocessors` may have been: machines
      # that divide a suite have to come to the same answer, or tests are lost.
      attr_accessor :split_classes

      # Modules whose way to run a class is Minitest's, whatever it looks like.
      attr_accessor :transparent

      # Such a class may have work we cannot see, and may not do with some of its tests only.
      def runs_itself?(suite)
        plain = [::Minitest::Runnable.singleton_class, *transparent]
        %i[run run_suite with_info_handler].any? { |name| !plain.include?(suite.method(name).owner) }
      end

      # Whether its tests are used to running each in another process.
      def single_tests?(suite) = split_classes && %i[random parallel].include?(suite.run_order)

      # Called for the number of workers, unless FastRspec was told one.
      attr_accessor :worker_count

      # See Configuration. FAST_RSPEC_WORKERS=1 is a serial run all the same.
      attr_accessor :every_worker

      def configuration
        config = FastRspec.configuration.dup
        told = config.workers_forced?
        # MT_CPU is minitest's own way to say how parallel a run may be.
        count = worker_count&.call || ENV.fetch('MT_CPU', nil) unless told
        config.workers = count if count
        config.every_worker = every_worker && !(told && config.workers == 1)
        config
      end
    end
  end
end
