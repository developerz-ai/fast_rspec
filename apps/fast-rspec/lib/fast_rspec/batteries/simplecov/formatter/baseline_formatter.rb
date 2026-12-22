# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/formatter/base'

module SimpleCov
  module Formatter
    # Writes the floors that Baseline checks files against, and raises those a run exceeds.
    class BaselineFormatter < Base
      def format(result)
        reached = floors(result)
        baseline = ::SimpleCov.baseline
        emit_status(baseline ? ratchet(baseline.ratchet(reached)) : generate(Baseline.generate(reached)))
      end

      private

      def generate(baseline)
        write(baseline)
        files = baseline.entries.size
        "Coverage baseline generated to #{displayable_output_path} (#{files} #{files == 1 ? 'file' : 'files'})"
      end

      def ratchet(outcome)
        changed = outcome.tightened.any? || outcome.pruned.any?
        write(outcome.baseline) if changed
        return "Coverage baseline unchanged at #{displayable_output_path}#{below(outcome.regressed)}" unless changed

        "Coverage baseline ratcheted to #{displayable_output_path} (#{outcome.tightened.size} tightened, " \
          "#{outcome.pruned.size} pruned)#{below(outcome.regressed)}"
      end

      def below(files)
        return if files.empty?

        count = files.size == 1 ? '1 file below its floor' : "#{files.size} files below their floors"
        ", #{count}: #{files.join(', ')}"
      end

      def floors(result)
        criteria = result.coverage_statistics.keys
        result.files.to_h do |file|
          reached = file.coverage_statistics.slice(*criteria).transform_values do |stats|
            { percent: ::SimpleCov.round_coverage(stats.percent), missed: stats.missed }
          end
          [file.project_filename, reached]
        end
      end

      def write(baseline) = AtomicFile.write(output_path, baseline.to_yaml)

      def output_path = File.expand_path(::SimpleCov.baseline_file, ::SimpleCov.root)

      def output_message(message) = message
    end
  end
end
