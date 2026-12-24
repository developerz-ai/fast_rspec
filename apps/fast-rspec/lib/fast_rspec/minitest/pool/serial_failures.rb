# frozen_string_literal: true

module FastRspec
  module MinitestPool
    # Marks in the runtime log which classes have failed in a run without workers, once all of it is over: nobody
    # counts there, and tests that wait for Minitest's own threads come after everything else.
    module SerialFailures
      # `units` are whole classes. With `filtered` only some of their tests have run, and that these have passed says
      # nothing about the others.
      def self.note(units, reporter, log, filtered:)
        results = reporter.reporters.grep(::Minitest::StatisticsReporter).flat_map(&:results)
        failed = results.reject { |result| result.passed? || result.skipped? }.to_set(&:klass)
        marked = units.select do |unit|
          again = failed.include?(unit.klass.name)
          log.mark(unit.group, failed: again) if again || !filtered
        end
        log.save if marked.any?
      end
    end
  end
end
