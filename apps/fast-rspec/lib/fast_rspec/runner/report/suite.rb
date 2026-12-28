# frozen_string_literal: true

module FastRspec
  module Runner
    class Report
      # What there is to say about the suite of one framework, as `--json` has it: docs/report.md names every key.
      class Suite
        # A change to the next run is worth a word if it saves this part of it, and so many seconds.
        SHARE = 0.1
        SECONDS = 1.0

        # A slow test or group is, if it takes this part of all the work longer than it might, and so many seconds.
        SLOW_SHARE = 0.02
        SLOW_SECONDS = 0.1

        # So many of the slowest.
        SLOWEST = 5

        # What a failure that does not come back says about its cause.
        CAUSES = {
          'port' => /EADDRINUSE|address already in use/i,
          'file' => /ENOENT|EEXIST|ENOTEMPTY|no such file|file exists|not empty/i,
          'time' => /Timeout|timed out|execution expired/
        }.freeze

        # `entries` has the Entry by the Group, `setup` is that of Ledger::SETUP or nil, `failed` are those of
        # FailedTests or nil.
        def initialize(framework, entries, setup, config, failed)
          @framework = framework
          @entries = entries
          @failed = failed
          @config = config
          @forecast = Forecast.new(entries, setup, config)
        end

        def to_h
          { framework: @framework, groups: @entries.size, tests: @entries.each_value.sum(&:tests),
            seconds: round(@forecast.work), failures: @failed.to_h.fetch(:count, 0), failed: failed,
            clashes: clashes, next_run: next_run, slowest: slowest }
        end

        private

        # The tests, by the last run, and the groups that others before it have left marked.
        def failed
          tests = @failed.to_h.fetch(:tests, []).map { |test| test.merge(run: command(test)) }
          files = tests.map { |test| test.fetch(:file) }
          groups = @entries.select { |group, entry| entry.failed && !files.include?(file(group)) }
          tests + groups.map { |group, _| { name: name(group), file: file(group), run: run(group) } }
        end

        # Of an error outside of all tests nothing but the whole suite can tell whether it is gone.
        def command(test) = (Report.command(test.fetch(:run)) if test.fetch(:run).any?)

        # Those that the next runs keep apart, the most frequent first.
        def clashes
          found = @entries.select { |_, entry| entry.apart.to_i.positive? }
          found = found.map do |group, entry|
            beside, apart, failure = entry.clashes.to_a
            { name: name(group), file: file(group), beside: beside, apart: apart, failure: failure,
              cause: cause(entry.clashes), runs_apart: entry.apart, run: run(group) }
          end
          found.sort_by { |clash| [-clash.values_at(:beside, :apart).sum(&:to_i), clash[:file]] }
        end

        def cause(clashes)
          return unless clashes

          CAUSES.find { |_, pattern| clashes.failure.match?(pattern) }&.first ||
            (clashes.apart.positive? ? 'chance' : 'shared')
        end

        def next_run
          { workers: @forecast.in_one_process? ? 1 : @forecast.workers, seconds: round(@forecast.seconds),
            start: round(@forecast.start), at_worst: at_worst, limits: @config.workers > 1 ? limits : [] }
        end

        # A group that takes more than a worker's share is divided if it can be. Nobody knows before a run has tried,
        # and the first one has no times to go by. Nil if that makes no difference.
        def at_worst
          return if @forecast.in_one_process?

          whole = untried.transform_values { |entry| with(entry, whole: RuntimeLog::Whole.new(*entry.first(2))) }
          return if whole.empty?

          seconds = @forecast.with(entries: @entries.merge(whole)).seconds
          return unless worth?(seconds - @forecast.seconds)

          group, = whole.max_by { |_, entry| entry.seconds }
          { seconds: round(seconds), name: name(group), file: file(group) }
        end

        def untried
          share = @forecast.work / @config.workers
          @entries.select { |_, entry| entry.whole.nil? && entry.tests > 1 && entry.seconds > share }
        end

        # What the run would be shorter without, the largest gain first. If that is nothing, it is all of the work, and
        # more workers may help.
        def limits
          found = worth_a_word([longest, kept_apart, start].compact)
          found.any? || @forecast.in_one_process? ? found : worth_a_word([work])
        end

        def worth_a_word(limits)
          limits.select { |limit| worth?(limit.fetch(:saves)) }.sort_by { |limit| -limit[:saves] }
        end

        def worth?(seconds) = seconds >= [SECONDS, @forecast.seconds * SHARE].max

        def saved_by(other) = round([@forecast.seconds - other.seconds, 0.0].max)

        # The part of a group that takes the longest, or a single test in it if more would be gained there.
        def longest
          group, entry, part = @forecast.longest
          [divided(group, entry, part), shortened(group, entry)].compact.max_by { |limit| limit[:saves] } if group
        end

        def divided(group, entry, part)
          return if part.tests == 1

          { kind: 'group', name: name(group), file: file(group), tests: part.tests, seconds: round(part.seconds),
            saves: saved_by_another(group, with(entry, whole: RuntimeLog::Whole.new(0.0, 0))) }
        end

        # As if the slowest test took as long as others do.
        def shortened(group, entry)
          test, seconds = entry.slow.max_by(&:last)
          return unless test

          less = seconds - [entry.usual, typical].min
          whole = entry.whole&.then { |part| RuntimeLog::Whole.new([part.seconds - less, 0.0].max, part.tests) }
          other = with(entry, slow: entry.slow.except(test), seconds: entry.seconds - less, whole: whole)
          { kind: 'test', name: test_name(group, test), file: file(group), tests: 1, seconds: round(seconds),
            saves: saved_by_another(group, other) }
        end

        def saved_by_another(group, entry) = saved_by(@forecast.with(entries: @entries.merge(group => entry)))

        def with(entry, **changes) = entry.dup.tap { |other| changes.each { |name, value| other[name] = value } }

        def kept_apart
          count = @entries.each_value.count { |entry| entry.apart.to_i.positive? }
          return if count.zero?

          others = @entries.transform_values { |entry| with(entry, apart: nil) }
          seconds = @entries.each_value.sum { |entry| entry.apart.to_i.positive? ? entry.seconds : 0.0 }
          { kind: 'apart', groups: count, seconds: round(seconds), saves: saved_by(@forecast.with(entries: others)) }
        end

        def start
          { kind: 'start', seconds: round(@forecast.start), saves: saved_by(@forecast.with(setup: nil)) }
        end

        def work
          more = @config.dup.tap { |config| config.workers = @config.workers * 2 }
          { kind: 'work', workers: more.workers, seconds: round(@forecast.work),
            saves: saved_by(Forecast.new(@entries, @forecast.setup, more)) }
        end

        # By what they take longer than others: a test than those in its group, a group than as many tests elsewhere.
        def slowest
          least = [@forecast.work * SLOW_SHARE, SLOW_SECONDS].max
          found = @entries.flat_map { |group, entry| [slow_group(group, entry), *slow_tests(group, entry)] }
          found.select { |slow| slow[:saves] >= least }.max_by(SLOWEST) { |slow| slow[:saves] }
        end

        def slow_group(group, entry)
          { name: name(group), file: file(group), tests: entry.tests, seconds: round(entry.seconds),
            saves: round((entry.usual - typical) * entry.tests), run: run(group) }
        end

        def slow_tests(group, entry)
          return [] if entry.tests == 1

          entry.slow.map do |test, seconds|
            { name: test_name(group, test), file: file(group), tests: 1, seconds: round(seconds),
              saves: round(seconds - entry.usual), run: run(group, test) }
          end
        end

        # What a test takes in a group like most.
        def typical
          @typical ||= @entries.each_value.map(&:usual).sort[(@entries.size - 1) / 2]
        end

        # RSpec's groups are called after their place in the file, which is of interest if there are several.
        def name(group)
          return group.name unless rspec?

          alone?(group) ? file(group) : "#{file(group)}[#{group.name}]"
        end

        def test_name(group, test) = rspec? ? test.delete_prefix('./') : "#{group.name}##{test}"

        def alone?(group)
          @files ||= @entries.keys.map(&:file).tally
          @files.fetch(group.file) == 1
        end

        def run(group, test = nil)
          return Report.command([test || name(group)]) if rspec?

          Report.command([file(group), *(['-n', test] if test)])
        end

        def file(group) = Partition.relative(group.file).delete_prefix('./')

        def rspec? = @framework == 'rspec'

        def round(seconds) = seconds.round(3)
      end
    end
  end
end
