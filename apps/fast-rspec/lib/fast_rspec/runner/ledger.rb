# frozen_string_literal: true

module FastRspec
  module Runner
    # Puts together what the units of a run took, for the runtime log to know about their groups.
    class Ledger
      # A group is divided once it takes more than a worker's share of the run. Which of its tests
      # are slow is of interest from the size on that is the share of one of this many workers.
      WORKERS = 64

      # Slow is a test that takes more than this part of its group's time.
      NOTABLE = 0.02

      # For so many complete runs a group that failed beside others, and passed alone, is kept apart
      # from them: a few the first time, as it may have been chance, a timeout under load say, and a
      # large group makes every such run longer. If it happens again it is no chance, but what it
      # clashes with may be gone some day.
      APART = 3
      APART_AGAIN = 20

      # A group that takes so many times a worker's share should have been divided. A little more than the share says
      # nothing: the plan went by the times of the run before.
      OUTSIZED = 1.25

      # Among the groups, what it takes until the first worker is ready: a second or more where
      # each one gets a database. Its number of tests is that of the workers there could be.
      SETUP = Group.new('.', 'starting workers').freeze

      # Filed under it like a test, see WarmUp.
      WARM_UP = 'warming up'

      # `sizes` has the number of tests by group; `filtered` says whether these are only some of
      # each group's, picked for this run.
      def initialize(log, sizes, filtered:, workers: FastRspec.configuration.workers)
        @log = log
        @sizes = sizes
        @filtered = filtered
        @workers = workers
        @entries = {}
        @longest = {}
        @incomplete = {}
        @clashed = {}
        @warm_up = WarmUp.new(log[SETUP]&.slow.to_h[WARM_UP])
      end

      # `count` tests of the group have run.
      def add(group, count, seconds, notes)
        entry = @entries[group] ||= RuntimeLog::Entry.new(0.0, 0, false, {})
        @incomplete[group] = true if notes.cut_short?
        notes.correct(seconds)
        entry.seconds += seconds
        entry.tests += count
        entry.failed ||= notes.failed?
        entry.slow.update(notes.slow)
        @longest[group] = [@longest[group], RuntimeLog::Whole.new(seconds, count)].compact.max_by(&:seconds)
        @warm_up.add(entry, notes.opening)
      end

      # Tests of the group have no result, as their worker died.
      def lost(group)
        notes = Notes.new
        notes.failed!
        notes.cut_short!
        add(group, 0, 0.0, notes)
      end

      # `failure` is a line on what failed, and passed when it ran again.
      def clashed(group, failure = '') = @clashed[group] ||= failure

      def record_setup(seconds) = @setup = seconds

      # Each time the workers are not worth that long a wait the number counts a little less, or one
      # taken on a bad day would never be taken again.
      def doubt_setup
        entry = @log[SETUP].dup
        entry.seconds *= 0.95
        entry.first_run = nil
        @log.replace(SETUP, entry)
      end

      def save
        @warm_up.deduct(@entries.values)
        save_setup
        total = @entries.sum { |_group, entry| entry.seconds }
        @outdated = outdated?
        @entries.each do |group, entry|
          complete?(group, entry) ? enter(group, entry, total) : enter_failure(group, entry)
        end
        drop_missing unless @filtered
        @log.save
        @log.part&.review(@log) unless @filtered
      end

      private

      def complete?(group, entry) = !@filtered && !@incomplete[group] && entry.tests == @sizes.fetch(group)

      # The log keeps the time of a group that is off by a hundredth of a second at most. With thousands of short groups
      # that adds up to more than all of them take, and by such a log a suite would have workers for good that is slower
      # with them. So if they are off all together, by enough to matter, all times are new.
      def outdated?
        known = @entries.select { |group, entry| @log[group] && complete?(group, entry) }
        before = known.sum { |group, _entry| @log[group].seconds }
        (known.sum { |_group, entry| entry.seconds } - before).abs > [before * 0.25, Staffing::WORTH_DIVIDING].max
      end

      def save_setup
        known = @log[SETUP]
        return unless @setup

        slow = @warm_up.seconds ? { WARM_UP => @warm_up.seconds } : known&.slow.to_h
        entry = RuntimeLog::Entry.new(@setup, @workers, false, slow)
        entry.first_run = true if @sizes.each_key.none? { |group| @log[group] }
        @log.record(SETUP, entry)
      end

      def enter(group, entry, total)
        notable = entry.seconds > total / WORKERS ? entry.seconds * NOTABLE : Float::INFINITY
        entry.slow = entry.slow.select { |_name, seconds| seconds > notable }
        entry.apart = runs_apart(group, entry)
        entry.clashes = clashes(group)
        entry.whole = whole(group, entry, total / @workers * OUTSIZED)
        @outdated ? @log.replace(group, entry) : @log.record(group, entry)
      end

      # Only a plan that knew of the time can tell, and only on workers. A run that had no reason to divide the group
      # leaves what is known.
      def whole(group, entry, limit)
        known = @log[group]
        return unless known
        if @setup.nil? || [known.seconds, entry.seconds].min < limit
          return (known.whole if known.tests == entry.tests)
        end

        longest = @longest.fetch(group)
        longest.seconds > limit ? longest : RuntimeLog::Whole.new(0.0, 0)
      end

      def clashes(group)
        known = @log[group]
        return known&.clashes unless @clashed[group]

        beside, apart = known&.clashes.to_a
        kept_apart = known&.apart.to_i.positive?
        RuntimeLog::Clashes.new(beside.to_i + (kept_apart ? 0 : 1), apart.to_i + (kept_apart ? 1 : 0), @clashed[group])
      end

      # Each run that the group gets through takes one off. At 0 it is like any other, but known.
      def runs_apart(group, entry)
        left = @log[group]&.apart
        return left ? APART_AGAIN : APART if @clashed[group]
        return left if left.nil? || entry.failed

        [left - 1, 0].max
      end

      # A part of a group says nothing about the time of the whole, but a failure in it is one: for the next run
      # of this machine. The log of a part of the suite is for its times only.
      def enter_failure(group, entry)
        return if @log.part

        return unless entry.failed || @clashed[group]

        # Of a group whose worker died nothing else may be known. As with RuntimeLog#mark, one test stands for all.
        known = @log[group]&.dup || entry.dup.tap { |own| own.tests = [own.tests, 1].max }

        known.failed ||= entry.failed
        known.clashes = clashes(group)
        known.apart = runs_apart(group, entry) if @clashed[group]
        @log.record(group, known)
      end

      def drop_missing
        names = @sizes.keys.group_by(&:file).transform_values { |groups| groups.map(&:name) }
        @log.left_out.merge(names).each { |file, present| @log.keep_only(file, present) }
      end
    end
  end
end
