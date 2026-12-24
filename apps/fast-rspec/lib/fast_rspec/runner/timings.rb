# frozen_string_literal: true

module FastRspec
  module Runner
    # Makes the file with timings that a project keeps in its repository, from the log of a full run or
    # from those of all parts of a divided one. Whoever makes it, on whichever machine: a line changes only
    # if its group takes another share of the time than before, so that the file causes no needless diffs.
    class Timings
      GUIDE = 'https://github.com/developerz-ai/fast_rspec/blob/main/docs/ci.md'

      HEADER = '# Made by `fast_rspec timings`: seconds, tests, -, file, test class or top-level group; below the ' \
               "longest their slow tests\n"

      # What is off by no more than this part, or by so many seconds, stays as it is.
      CLOSE = 0.25
      TRIFLE = 0.01

      # A test is named if it takes so many times as long as the average of its group. What is said of the group
      # goes for the others.
      SLOW = 1.5

      # A slow test that is off by less than this part of its group's time changes nothing about where to cut
      # the group.
      MATTERS = 0.05

      # Nobody thinks of more machines than this, or of several for so many seconds of work. So the slow tests
      # are of interest only for groups that take a larger part of the suite.
      MACHINES = 20
      SHORT = 60

      # How much longer than the first the second time of the pairs is, by the ratio in the middle: groups
      # that have become slow do not change it as long as they are few.
      def self.pace(pairs)
        ratios = pairs.filter_map { |before, now| now / before if before.positive? && now.positive? }.sort
        ratios.empty? ? 1.0 : ratios[ratios.size / 2]
      end

      def initialize(root: Dir.pwd, out: $stdout)
        @root = root
        @path = File.join(root, RuntimeLog::TIMINGS)
        @out = out
      end

      # From these logs, or else from this machine's own. Returns the exit code.
      def update(files)
        unreadable = files.reject { |file| File.file?(file) }
        return failed("no file #{unreadable.join(', ')}") if unreadable.any?

        logs = files.map { |file| RuntimeLog.new(file, root: @root) }
        plans = Partition.different_plans(logs)
        return failed(format(PLANS, plans.join(' and '))) if plans

        logs << RuntimeLog.local(@root) if files.empty?
        measured = measured(logs)
        return failed(files.empty? ? NOTHING_YET : "no timings in #{files.join(', ')}") if measured.empty?

        enter(measured)
      rescue SystemCallError => e
        failed("#{RuntimeLog::TIMINGS} not written: #{e.message}")
      end

      # Without workers a run keeps no log, or not of everything.
      NOTHING_YET = 'no timings here yet. Run the whole suite once. If it runs in one process, do that with ' \
                    '`--partition 1/1`, and name the log which that leaves in tmp/fast_rspec/'

      PLANS = 'these logs go by different plans, %s. If they are of one run, its machines did not have the same ' \
              "tests in the same order, and some may have run twice and others not at all: #{GUIDE}#one-plan".freeze
      private_constant :NOTHING_YET, :PLANS

      private

      def failed(problem)
        Runner.say(problem)
        1
      end

      def enter(measured)
        known = RuntimeLog.new(@path, root: @root).to_h
        timings = merge(known, measured)
        store(timings, known) unless timings == known
        report(timings, known)
      end

      def measured(logs)
        logs.map(&:to_h).reduce { |all, log| all.merge(log) { |_, one, other| sum(one, other) } }
            .select { |group, _| group.file != Ledger::SETUP.file && exist?(group) }
      end

      # Of a group that was divided.
      def sum(one, other)
        RuntimeLog::Entry.new(one.seconds + other.seconds, one.tests + other.tests, false,
                              one.slow.merge(other.slow) { |_, *seconds| seconds.sum })
      end

      def exist?(group) = File.exist?(File.absolute_path(group.file, @root))

      # Files that were not measured keep what is known of them.
      def merge(known, measured)
        files = measured.keys.to_set(&:file)
        others = known.reject { |group, _| files.include?(group.file) || !exist?(group) }
        pace = pace(known, measured)
        long = measured.each_value.sum(&:seconds) / MACHINES
        others.merge(measured.to_h do |group, entry|
          [group, refresh(known[group], scaled(entry, pace, entry.seconds > long))]
        end)
      end

      def pace(known, measured)
        both = measured.select { |group, _| known.key?(group) }
        Timings.pace(both.map { |group, entry| [expected(known[group], entry), entry.seconds] })
      end

      # What as many tests took then.
      def expected(known, entry) = known.average * entry.tests

      # What the entry would be on the machine that the known ones are from.
      def scaled(entry, pace, long)
        notable = [entry.seconds * Ledger::NOTABLE, entry.average * SLOW].max
        slow = long ? entry.slow.select { |_, time| time > notable } : {}
        RuntimeLog::Entry.new(entry.seconds / pace, entry.tests, false, slow.transform_values { |time| time / pace })
      end

      def refresh(known, now)
        return known if known && close?(expected(known, now), now.seconds, TRIFLE) && slow_as_before?(known, now)

        slow = now.slow.to_h do |test, time|
          before = known&.slow&.[](test)
          [test, before && close?(before, time, 0) ? before : rounded(time)]
        end
        RuntimeLog::Entry.new(rounded(now.seconds), now.tests, false, slow)
      end

      def close?(before, now, trifle) = (before - now).abs <= [before * CLOSE, trifle].max

      def slow_as_before?(known, now)
        now.slow.empty? || (known.slow.keys | now.slow.keys).all? do |test|
          close?(known.slow.fetch(test, known.usual), now.slow.fetch(test, now.usual), now.seconds * MATTERS)
        end
      end

      # To two digits.
      def rounded(seconds) = seconds.zero? ? seconds : seconds.round(1 - Math.log10(seconds).floor).to_f

      def store(timings, known)
        log = RuntimeLog.new(@path, root: @root, anew: known.keys.map(&:file))
        timings.each { |group, entry| log.replace(group, entry) }
        log.store(HEADER)
      end

      def report(timings, known)
        changed = timings.count { |group, entry| known[group] != entry }
        gone = (known.keys - timings.keys).size
        @out.puts "#{RuntimeLog::TIMINGS}: #{timings.size} test classes or top-level groups, " \
                  "#{changed} new or changed, #{gone} gone", *limit(timings), *unknown_files(timings)
        0
      end

      def limit(timings)
        total = timings.sum { |_, entry| entry.seconds }
        group, longest = timings.max_by { |_, entry| entry.seconds }
        return if total < SHORT || (machines = (total / longest.seconds).ceil) > MACHINES

        "A single class or top-level group, in #{group.file}, takes #{longest.seconds.round} of #{total.round} s. If " \
          "its tests have to stay together, more than #{machines} machines gain nothing"
      end

      # A log can come from a run of a few files. These may also have no tests, or none that run by default.
      def unknown_files(timings)
        files = Dir.glob([Doctor::Suites::SPECS, Doctor::Suites::TESTS], base: @root).grep_v(Doctor::HELPER)
        files -= timings.keys.map { |group| group.file.delete_prefix('./') }
        "No timings for #{files.size} test files, such as #{files.min}. Was it the whole suite?" if files.any?
      end
    end
  end
end
