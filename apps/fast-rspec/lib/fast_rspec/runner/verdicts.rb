# frozen_string_literal: true

module FastRspec
  module Runner
    # Decides which result of a unit counts. One that has failed may owe that to the units beside or
    # before it, so its result is held back, and it runs again when the others are done: alone, in
    # a worker that has run nothing yet. Only what fails then, too, has failed.
    class Verdicts
      # What became of a unit: its payload, or else the reason why there is none. `partly` has the
      # seconds that a second run should take which leaves out some of its tests, `position` the number of
      # units its worker had run by then, this one included.
      Answer = Struct.new(:index, :worker, :payload, :reason, :seconds, :notes, :partly, :position) do
        def self.lost(index, worker, reason, seconds = 0.0) = new(index, worker, nil, reason, seconds, nil)

        def failed? = reason ? true : notes.failed?
        def cut_short? = reason ? false : notes.cut_short?
      end

      # A unit of which something failed at first and passed alone, and what.
      Clash = Struct.new(:index, :id, :failure, :worker, :position) do
        # The units its worker had run by then, this one the last.
        def ran = worker.history.take(position)
      end

      # When so many in a row fail again, the others will have reasons of their own, too.
      ENOUGH = 5

      # The same once this part of the time the run has taken, and at least so many seconds, went
      # into units that failed again.
      SHARE = 0.25
      GRACE = 3

      # Seconds of silence after which one would wonder what the run is doing.
      NOTICEABLE = 2

      attr_reader :driver, :scheduler

      # `unconfirmed` is the number of failures that count without a second run, in a run that has not ended early.
      attr_reader :unconfirmed

      def initialize(driver, scheduler)
        @driver = driver
        @scheduler = scheduler
        @begun = clock
        @held = []
        @clashes = []
        @excused = {}
        @confirmed = {}.compare_by_identity
        @unconfirmed = 0
        @ended = @paused = @interrupted = @begun_units = false
        forgive
      end

      # In the order of a serial run.
      def clashes = @clashes.sort_by(&:index)

      # In a signal handler: what comes in from now on may have been cut off by the user.
      def interrupted
        @interrupted = true
        @driver.interrupted
      end

      # Nothing more is to be run.
      def ended? = @ended

      # Failures are to be confirmed before anything else runs.
      def paused? = @paused

      # Whether units that failed run again.
      def confirm? = @scheduler.confirm?

      # Whether this unit has failed again, alone, or in the first place without others around.
      def confirmed?(unit) = @confirmed.key?(unit)

      # Whether the runtime log will keep the clashing units apart next time.
      def remembered? = @scheduler.remembers?

      # The directory without which it will not, though it could. Else nil.
      def directory_to_keep = @scheduler.directory_to_keep

      # `final` says that the unit ran as it would in a serial run, or already alone.
      def take(answer, final: false)
        @begun_units = true
        return decide(answer) if @again

        @confirmed[unit(answer)] = true if final && answer.failed?
        return report(answer) if final || !confirm? || !answer.failed?
        return give_up(answer) if hopeless?(answer)

        hold(answer)
      end

      # This worker could not be set up, for that reason. Said as soon as another one could.
      def excuse(id, reason)
        @excused[id] = reason
        mention_excused if @set_up
      end

      def set_up
        @set_up = true
        mention_excused
      end

      # No worker could be set up, or none that is left for so many units. Without a `payload` the suite had no part in
      # it, a server without a connection for any of them say, so there is nothing for the driver to report.
      def unfit(payload, reason, count)
        raise BootError, Aftermath.not_set_up(reason, count, again: !@again.nil?) if @begun_units
        raise BootError, "no worker could be started. #{reason}" unless payload

        @excused.clear
        @ended = true
        @driver.unfit(payload)
      end

      # Yields the index of one unit after the other that has to run again, alone, those that take long
      # after the others. Last come those that failed the last time, too: they are the ones most likely to
      # use up the patience for all.
      def run_again(&)
        @paused = false
        @held.sort_by! do |answer|
          [@scheduler.failed?(answer.index) ? 1 : 0, expected(answer) > GRACE ? 1 : 0, answer.index]
        end
        announce
        run_first_again(&) until @held.empty? || ended? || @interrupted || hopeless?(@held.first)
        release
      rescue BootError => e # everything else has run, and what failed has failed
        Runner.interject(e.message)
        release
      end

      # The results held back count after all, as there will be no others.
      def release
        @again = nil
        give_up(@held.shift) until @held.empty?
      end

      private

      # `soon` if the failure may be what ends the run.
      def hold(answer)
        soon = @driver.fail_fast? || answer.cut_short?
        answer.position = answer.worker.history.size
        @held << answer
        @paused = true if soon
        answer.partly = @driver.held(unit(answer), answer.payload, soon)
      end

      def run_first_again
        @again = @held.first
        started = clock
        yield @again.index
        @wasted += clock - started if @in_a_row.positive?
        give_up(@held.shift) if @again # its second run was cut short
      ensure
        @again = nil
      end

      def decide(answer)
        return if @interrupted && answer.cut_short? # then the first result says more

        first = @held.shift
        @again = nil
        cleared, ended_early = compare(first, answer)
        cleared ? clash(first, cleared) : @in_a_row += 1
        @confirmed[unit(answer)] = true if answer.failed? && !ended_early
        report(answer)
      end

      # Leaves in the second answer what counts, and returns what it clears of the first, and whether it
      # has ended before it came to all that had failed.
      def compare(first, second)
        return if second.reason
        return second.failed? ? nil : Aftermath.line(first.reason) if first.reason

        if first.partly # then the first run is the one that the runtime log has to know about
          second.seconds = first.seconds
          second.notes = first.notes
        end
        second.payload, second.notes.failed, *rest = @driver.compare(unit(first), first.payload, second.payload)
        rest
      end

      def clash(first, failure)
        forgive
        @clashes << Clash.new(first.index, @driver.id(unit(first)), failure, first.worker, first.position)
        @scheduler.clashed(first.index, failure)
      end

      def mention_excused
        return if @excused.empty?

        Runner.interject(Aftermath.excused(@excused.keys, (@excused.values.first unless @mentioned)))
        @mentioned = true
        @excused.clear
      end

      def forgive
        @in_a_row = 0
        @wasted = 0.0
      end

      # Every unit gets its chance as long as it may be the first that passes.
      def hopeless?(answer)
        return false if @in_a_row.zero?

        @in_a_row >= ENOUGH || @wasted + expected(answer) > [(clock - @begun) * SHARE, GRACE].max
      end

      # Seconds that its second run should take.
      def expected(answer) = answer.partly || answer.seconds

      def give_up(answer)
        @unconfirmed += 1 unless ended? # by `--fail-fast` say: what comes in after that is not reported
        report(answer)
      end

      def report(answer)
        unit = unit(answer)
        if answer.reason
          @scheduler.lost(answer.index)
          @driver.crashed(unit, answer.reason, answer.worker)
        else
          @scheduler.record(answer.index, answer.seconds, answer.notes)
          @ended = true if @driver.result(unit, answer.payload, answer.worker) == :stop
        end
      end

      def announce
        return if @held.sum(&:seconds) < NOTICEABLE

        Runner.interject "failures in #{@held.size} test classes or groups, which now run again, each alone"
      end

      def unit(answer) = @driver.units[answer.index]

      def clock = Clock.now
    end
  end
end
