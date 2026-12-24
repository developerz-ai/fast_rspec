# frozen_string_literal: true

module FastRspec
  module Impact
    # What `--changed` does around the run of one framework's suite.
    class Session
      # The exit codes of a run in which nothing is wrong but SimpleCov's thresholds, which some of the tests
      # alone cannot meet.
      CLEAN = [0, 2, 3].freeze

      # So many reasons are named.
      REASONS = 3

      def initialize(suite, log: Runner::RuntimeLog.local)
        @suite = suite
        @log = log
        @path, @others = [suite.framework, *(%i[rspec minitest] - [suite.framework])].map do |framework|
          log.beside("changed-#{framework}")
        end
      end

      # Returns the arguments to start the suite with, or nil if none of its tests has to run.
      def prepare
        @record = load_record
        @snapshot = Snapshot.new(Dir.pwd, outside: outside)
        @selection = Selection.new(@record, @snapshot, @suite)
        Runner.say("--changed: #{summary}")
        return if @selection.reasons.empty? && !other_classes?

        record
        arguments
      end

      private

      # What the project's other suite writes has changed since this one has run.
      def load_record = Record.load(@path).tap { |record| record.outputs.concat(Record.load(@others).outputs) }

      def arguments
        return @suite.narrowed(@selection.reasons.keys) if @suite.by_file? && !all?

        choose unless @suite.by_file?
        @suite.arguments
      end

      # Gems that are part of the project, a Gemfile.lock elsewhere, and what else the tests have loaded.
      def outside
        root = File.realpath(Dir.pwd)
        gems = Gem.loaded_specs.each_value.map(&:full_gem_path).reject { |path| Snapshot.of_a_gem?(path) }
        lock = "#{ENV.fetch('BUNDLE_GEMFILE', nil)}.lock"
        loaded = @record.files.keys.select { |name| name.start_with?('/') }
        [*gems, lock, *loaded].select { |path| File.exist?(path) }.map { |path| File.realpath(path) }.uniq
                              .reject { |path| "#{path}/".start_with?("#{root}/") }
      end

      # Whether classes may turn up in these files that are filed under others: nobody has asked for those, so they are
      # not among the reasons.
      def other_classes? = !@suite.by_file? && !@suite.whole? && @selection.anything_changed?

      def choose = Runner::Partition.stand_in = @choice = Choice.new(@record, @selection, @suite, @log)

      def record
        config = FastRspec.configuration
        @recording = Recording.new(@snapshot, workers: (config.workers if config.workers_forced?))
        # With one the tests would run in this very process, where there is nothing to learn. So it is two that are
        # asked for, and still one that there is at a time.
        config.workers = [config.workers, 2].max
        pid = Process.pid
        # What is registered first runs last.
        at_exit { finish($!) if Process.pid == pid } # rubocop:disable Style/SpecialGlobalVars -- needs no library
        @recording.start
      end

      def finish(error)
        status = error.is_a?(SystemExit) ? error.status : error && 1
        # Something else than a test is wrong, which has to come up again.
        return if status && !CLEAN.include?(status) && !@recording.failures?
        return Runner.say(NOTHING_LEARNED) unless @recording.began?
        return Runner.say(NO_PLACE) unless @path

        lesson = Lesson.new(@recording, @selection, @record, @snapshot, @suite, @choice).record
        @log.make_directory
        lesson.save(@path)
      rescue SystemCallError, JSON::GeneratorError => e # the latter for a name in no valid encoding
        Runner.say "what --changed has learned is not saved: #{e.message}"
      end

      NOTHING_LEARNED = '--changed has learned nothing, as these tests did not run in worker processes. Next time ' \
                        'they run again'
      NO_PLACE = 'there is no place here to keep what --changed has learned, so all tests will run the next time ' \
                 'as well. A tmp/ directory in the project would be one'
      private_constant :NOTHING_LEARNED, :NO_PLACE

      def all? = @selection.reasons.size == @suite.files.size

      def summary
        files = @suite.files.size
        return "all #{files} test files, as nothing is known here yet" if @record.groups.empty?
        return "none of #{files} test files#{reason_for_none}" if @selection.reasons.empty?

        "#{all? ? 'all' : "#{@selection.reasons.size} of"} #{files} test files: #{because.join('; ')}"
      end

      def reason_for_none
        other_classes? ? ' by what is known of them' : ', as nothing has changed that they need'
      end

      def because
        reasons = @selection.reasons.each_value.tally
        unknown = reasons.delete(Selection::UNKNOWN)
        failed = reasons.delete(Selection::FAILED)
        [(edited(reasons.sort_by { |name, count| [-count, name] }.map(&:first)) if reasons.any?),
         ("nothing is known of #{unknown}" if unknown), ("#{failed} yet to pass" if failed)].compact
      end

      def edited(names)
        named = names.first(REASONS)
        others = names.size - named.size
        "#{named.join(', ')}#{" and #{others} more" if others.positive?} changed"
      end
    end
  end
end
