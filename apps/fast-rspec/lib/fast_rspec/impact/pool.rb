# frozen_string_literal: true

require 'delegate'

module FastRspec
  module Impact
    # Forked workers that run a single unit each. What a test leaves in memory, a list that is read only once say,
    # would have the next one in the same process do without code on which it depends.
    class Pool < Runner::ForkPool
      # What Runner.pool_for returns as long as something is recorded.
      module Always
        attr_accessor :recording

        def pool_for(driver, scheduler, config = FastRspec.configuration)
          recording.begin(driver)
          workers = recording.workers || [config.workers, room].min
          driver.units.empty? ? super : Pool.new([workers, driver.units.size].min, recording)
        end
      end

      def initialize(size, recording)
        super(size)
        @recording = recording
      end

      # Its hook comes after those that load something for all workers.
      def run(driver, scheduler)
        Runner::Hooks.on(:before_fork, :impact) { @recording.settle }
        super(Driver.new(driver, @recording), Scheduler.new(scheduler, @recording))
      end

      private

      def supervisor_of(indexes, staffing, **)
        Supervisor.new(@verdicts, staffing, indexes, **) { |id| start(id, @verdicts.driver) }
      end

      # Has each worker report, as the last thing it sends, which files its unit needed.
      class Driver < SimpleDelegator
        def initialize(driver, recording)
          super(driver)
          @recording = recording
        end

        def boot(id)
          @report = Report.new(@recording.trace)
          super
        end

        def call(unit, notes)
          @report.unit = id(unit)
          super
        end

        def shutdown = [super, @report]

        # There is a worker for each unit, and few of them have room at a time.
        def cleans_up_last? = false

        def finished((payload, report), worker)
          @recording.add(report)
          super(payload, worker)
        end
      end

      # Puts first what somebody who has just edited a file waits for, beside what has failed. And hears what the
      # verdict on each unit is, once it is final.
      class Scheduler < SimpleDelegator
        def initialize(scheduler, recording)
          super(scheduler)
          @recording = recording
        end

        def failed?(index) = super || @recording.near?(index)

        def record(index, seconds, notes)
          @recording.decide(index, passed: !notes.failed? && !notes.cut_short?)
          super
        end

        def lost(index)
          @recording.decide(index, passed: false)
          super
        end

        def clashed(index, *)
          @recording.distrust(index)
          super
        end
      end

      # For each unit another worker, however short it is.
      class Supervisor < Runner::Supervisor
        private

        def hire
          [@queue.size - @slots.each_value.count { |slot| useful?(slot) }, 0].max.times do
            start(free_id) if vacancies? && !stopped?
          end
        end

        def useful?(slot) = slot.state == :booting

        def take(slot)
          index = @queue.next_after(slot.last) { true } if slot.last.negative?
          return [] unless index

          @queue.take(index)
          [slot.last = index]
        end
      end
    end
  end
end
