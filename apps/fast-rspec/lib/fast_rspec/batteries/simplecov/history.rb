# frozen_string_literal: true

require 'json'
require 'open3'
require 'time'
require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # The percentages of the last runs that met their limits, for trends and drop_baseline.
  module History
    ENVELOPE = 'simplecov_history'
    FORMAT_VERSION = 1

    class << self
      def history_path = File.join(::SimpleCov.coverage_path, '.history.json')

      def record(result)
        return if ::SimpleCov.history_limit.zero?

        payload = { ENVELOPE => { 'format_version' => FORMAT_VERSION, 'entries' => entries_with(result) } }
        AtomicFile.write(history_path, "#{JSON.pretty_generate(payload)}\n")
      end

      def read
        content = File.exist?(history_path) ? File.read(history_path, encoding: Encoding::UTF_8) : ''
        return [] if content.strip.empty?

        history = JSON.parse(content)
        envelope = history[ENVELOPE] if history.is_a?(Hash)
        entries = envelope['entries'] if envelope.is_a?(Hash)
        entries.is_a?(Array) ? entries : invalid
      rescue JSON::ParserError
        invalid
      end

      # What the file would hold with this run in it.
      def entries_with(result) = [*read, entry(result)].last(::SimpleCov.history_limit)

      # [branch, commit]; nil for what git does not know, such as the branch of a detached head.
      def git_info
        branch = git('rev-parse', '--abbrev-ref', 'HEAD')
        [(branch unless branch == 'HEAD'), git('rev-parse', 'HEAD')]
      end

      private

      def entry(result)
        branch, commit = git_info
        criteria = result.coverage_statistics.keys
        {
          'created_at' => result.created_at.getutc.iso8601,
          'branch' => branch,
          'commit' => commit,
          'totals' => percentages(result, criteria),
          'groups' => result.groups.transform_values { |files| percentages(files, criteria) },
          'files' => result.files.to_h { |file| [file.project_filename, percentages(file, criteria)] }
        }
      end

      def percentages(source, criteria)
        criteria.to_h do |criterion|
          [criterion.to_s, ::SimpleCov.round_coverage(source.coverage_statistics[criterion].percent)]
        end
      end

      def git(*)
        output, status = Open3.capture2e('git', '-C', ::SimpleCov.root.to_s, *)
        output.force_encoding(Encoding::UTF_8).strip if status.success?
      rescue SystemCallError, IOError
        nil # no git here, or the suite closed $stderr, without which Ruby starts no process
      end

      def invalid
        warn '[SimpleCov]: Warning! Parsing JSON content of .history.json failed, starting a fresh history'
        []
      end
    end
  end
end
