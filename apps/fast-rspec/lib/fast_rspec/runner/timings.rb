# frozen_string_literal: true

module FastRspec
  module Runner
    # Makes the file with timings that a project keeps in its repository, from the log of a full run or
    # from those of all parts of a divided one. Whoever makes it, on whichever machine: a line changes only
    # if its group takes another share of the time than before, so that the file causes no needless diffs.
    class Timings
      GUIDE = 'https://github.com/developerz-ai/fast_rspec/blob/main/docs/ci.md'

      HEADER = "# Made by `fast_rspec timings`: seconds, tests, -, file, test class or top-level group\n"

      # What is off by no more than this part, or by so many seconds, stays as it is.
      CLOSE = 0.25
      TRIFLE = 0.01

      # Nobody thinks of more machines than this, or of several for so many seconds of work.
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

        measured = measured(files)
        return failed(files.empty? ? NOTHING_YET : "no timings in #{files.join(', ')}") if measured.empty?

        known = RuntimeLog.new(@path, root: @root).to_h
        timings = merge(known, measured)
        store(timings, known) unless timings == known
        report(timings, known)
      rescue SystemCallError => e
        failed("#{RuntimeLog::TIMINGS} not written: #{e.message}")
      end

      # Without workers a run keeps no log, or not of everything.
      NOTHING_YET = 'no timings here yet. Run the whole suite once. If it runs in one process, do that with ' \
                    '`--partition 1/1`, and name the log which that leaves in tmp/fast_rspec/'
      private_constant :NOTHING_YET

      private

      def failed(problem)
        Runner.say(problem)
        1
      end

      def measured(files)
        logs = files.map { |file| RuntimeLog.new(file, root: @root) }
        logs << RuntimeLog.local(@root) if files.empty?
        logs.map(&:to_h).reduce(:merge).except(Ledger::SETUP).select { |group, _| exist?(group) }
      end

      def exist?(group) = File.exist?(File.absolute_path(group.file, @root))

      # Files that were not measured keep what is known of them.
      def merge(known, measured)
        files = measured.keys.to_set(&:file)
        others = known.reject { |group, _| files.include?(group.file) || !exist?(group) }
        both = measured.select { |group, _| known.key?(group) }
        pace = Timings.pace(both.map { |group, entry| [expected(known[group], entry), entry.seconds] })
        others.merge(measured.to_h { |group, entry| [group, refresh(known[group], entry, entry.seconds / pace)] })
      end

      # What as many tests took then.
      def expected(known, entry) = known.average * entry.tests

      def refresh(known, entry, seconds)
        if known
          before = expected(known, entry)
          return known if (before - seconds).abs <= [before * CLOSE, TRIFLE].max
        end
        RuntimeLog::Entry.new(rounded(seconds), entry.tests, false, {})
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

        "More than #{machines} machines would gain nothing: a single class or top-level group, in #{group.file}, " \
          "takes #{longest.seconds.round} of #{total.round} s"
      end

      # A log can come from a run of a few files. These may also have no tests, or none that run by default.
      def unknown_files(timings)
        files = Doctor::SUITES.values.flat_map { |pattern| Dir.glob(pattern, base: @root) }.grep_v(Doctor::HELPER)
        files -= timings.keys.map { |group| group.file.delete_prefix('./') }
        "No timings for #{files.size} test files, such as #{files.min}. Was it the whole suite?" if files.any?
      end
    end
  end
end
