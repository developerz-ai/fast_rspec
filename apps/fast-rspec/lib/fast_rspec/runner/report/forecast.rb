# frozen_string_literal: true

module FastRspec
  module Runner
    class Report
      # How long the tests of a suite will take, going by the runtime log. It is the code of a run that decides on the
      # number of workers and on who gets what, only that here nothing runs and the clock is a sum. What comes before
      # the first worker is started, such as loading the app, no log knows.
      class Forecast
        # Stands in for the driver of a frontend: a unit is the Group that its time is filed under.
        class Driver
          attr_reader :units

          def initialize(log)
            @units = log.units.keys
            @log = log
          end

          def id(unit) = unit.name
          def group(unit) = unit
          def weight(unit) = @log.units.fetch(unit).tests
          def tests(_unit) = []
          def filtered? = false
          def failed_before?(_unit) = false
          def exclusive?(_unit) = false
        end

        # The parts that the groups would be divided into, each with an Entry of its own. The scheduler takes it for the
        # log.
        class Parts < RuntimeLog
          attr_reader :units

          # `entries` are those of whole groups.
          def initialize(entries, setup, workers)
            super(nil)
            replace(Ledger::SETUP, setup) if setup
            @entries = entries
            @share = entries.each_value.sum(&:seconds) / workers
            @origins = {}
            @units = entries.flat_map { |group, entry| divide(group, entry) }.to_h
            @units.each { |group, entry| replace(group, entry) }
          end

          # The group that the unit is a part of, its Entry, and that of the unit.
          def origin(unit)
            group = @origins.fetch(unit, unit)
            [group, @entries.fetch(group), @units.fetch(unit)]
          end

          private

          def divide(group, entry)
            return [[group, entry]] if entry.seconds <= @share * 1.01 || entry.whole&.tests == entry.tests

            parts(group, entry).each_with_index.map do |part, index|
              unit = Group.new(group.file, "#{group.name}, part #{index + 1}")
              @origins[unit] = group
              [unit, Entry.new(part.seconds, part.tests, entry.failed, {}, entry.apart)]
            end
          end

          def parts(group, entry)
            whole = entry.whole
            whole.nil? || whole.tests.zero? ? cut(group, entry) : [whole, *cut(group, without(entry, whole))]
          end

          # The log does not say which tests these are.
          def without(entry, whole)
            Entry.new([entry.seconds - whole.seconds, 0.0].max, entry.tests - whole.tests, entry.failed, {})
          end

          # As the frontends do, whose order of the tests is another one. That of the slow ones is in the log.
          def cut(group, entry)
            names = entry.slow.keys + Array.new([entry.tests - entry.slow.size, 0].max)
            log = RuntimeLog.new(nil).tap { |all| all.replace(group, entry) }
            estimates = Estimates.new(log)
            estimates.cut(group, names, @share / 2).map do |range|
              tests = names[range]
              Whole.new(estimates.seconds(group, tests.size) { tests }, tests.size)
            end
          end
        end

        # That of Ledger::SETUP.
        attr_reader :setup

        # Workers there may be. A run that is not worth them has one, which is this process.
        attr_reader :workers

        # `entries` has the Entry by the Group, `setup` is that of Ledger::SETUP or nil.
        def initialize(entries, setup, config)
          @entries = entries
          @setup = setup
          @config = config
          @parts = Parts.new(entries, setup, config.workers)
          driver = Driver.new(@parts)
          @scheduler = Scheduler.new(driver, @parts)
          @pool = Runner.pool_for(driver, @scheduler, config)
          @workers = @pool.size
        end

        # Seconds that the tests take one after another.
        def work = @entries.each_value.sum(&:seconds)

        def in_one_process? = @pool.kind == :serial

        # Seconds that a worker is busy with other things than the tests: until it is ready, and as the first of them
        # finds nothing loaded.
        def start = @setup.to_a.first.to_f + warm_up

        def seconds
          @seconds ||= in_one_process? ? warm_up + work : beside_each_other(shared) + one_after_another(alone)
        end

        # The part that takes the longest, as [Group, Entry] of the whole group and the part's own Entry. Not of those
        # that run alone.
        def longest
          index = shared.max_by { |one| @scheduler.cost(one) }
          @parts.origin(@parts.units.keys[index]) if index
        end

        # The same if things were different.
        def with(entries: @entries, setup: @setup) = self.class.new(entries, setup, @config)

        private

        def warm_up = @setup ? @setup.slow.fetch(Ledger::WARM_UP, 0.0) : 0.0

        def alone = divided.first
        def shared = divided.last
        def divided = @divided ||= @scheduler.divide

        def one_after_another(units)
          units.empty? ? 0.0 : start + units.sum { |index| @scheduler.cost(index) }
        end

        # A worker is the time at which it is free and the last unit that it had, see WorkQueue.
        def beside_each_other(units)
          queue = WorkQueue.new(@scheduler, units, @workers, urgent: units.select { |index| @scheduler.failed?(index) })
          crew = Array.new(headcount(queue)) { [start, -1] }
          until queue.empty?
            worker = crew.delete_at(crew.index(crew.min))
            crew << worker if hand_out(queue, worker, crew)
          end
          crew.map(&:first).max || 0.0
        end

        def headcount(queue)
          wanted = Staffing.new(@workers, all: @config.workers_forced?).wanted(queue.seconds(0), queue.tests)
          [wanted, queue.size].min
        end

        # Returns whether the worker stays. One that has come too far for what is left does not, but another takes its
        # place if nobody else is there for that, or if it is worth the wait.
        def hand_out(queue, worker, others)
          useful = others.count { |_, last| queue.open_to?(last) }
          index = queue.next_after(worker.last) { useful.positive? }
          return false if index.nil? && useful.positive? && queue.seconds(0) < start * (useful + 1)

          queue.take(index) if index
          worker[0] += index ? @scheduler.cost(index) : start
          worker[1] = index || -1
          true
        end
      end
    end
  end
end
