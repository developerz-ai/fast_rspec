# frozen_string_literal: true

require 'json'
require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # Keeps the results of several test suites in coverage/.resultset.json and merges them.
  module ResultMerger
    class << self
      def resultset_path = File.join(::SimpleCov.coverage_path, '.resultset.json')
      def resultset_writelock = "#{resultset_path}.lock"

      # Merges the given files and stores the outcome as this project's resultset entry.
      def merge_and_store(*file_paths, ignore_timeout: false)
        result = merge_results(*file_paths, ignore_timeout: ignore_timeout)
        store_result(result) if result
        result
      end

      def merge_results(*file_paths, ignore_timeout: false)
        build_result(file_paths.flat_map { |path| entries(parse_json(read_file(path)), ignore_timeout) })
      end

      # Everything stored within merge_timeout; nil when there is nothing.
      def merged_result = build_result(entries(read_resultset, false))

      def read_resultset
        content = synchronize_resultset { read_file(resultset_path) }
        parse_json(content)
      end

      def store_result(result)
        synchronize_resultset do
          command_name, data = result.to_hash.first
          resultset = read_resultset.merge(command_name => printable(data))
          File.write(resultset_path, "#{JSON.pretty_generate(resultset)}\n")
        end
        true
      end

      # Holds the file lock that other processes wait for. Nested calls just run.
      def synchronize_resultset
        return yield if Thread.current.thread_variable_get(:simplecov_resultset_locked)

        File.open(resultset_writelock, 'w') do |lock|
          lock.flock(File::LOCK_EX)
          Thread.current.thread_variable_set(:simplecov_resultset_locked, true)
          yield
        ensure
          Thread.current.thread_variable_set(:simplecov_resultset_locked, nil)
        end
      end

      private

      # JSON would turn the branch keys into the same strings, more slowly.
      def printable(data)
        return data unless ::SimpleCov.branch_coverage? && data.is_a?(Hash)

        { **data, 'coverage' => data.fetch('coverage').transform_values { |modes| printable_branches(modes) } }
      end

      def printable_branches(modes)
        return modes unless modes['branches']

        dump = SourceFile::KeyParser.method(:dump_branch)
        { **modes, 'branches' => modes['branches'].to_h { |key, arms| [dump.call(key), arms.transform_keys(&dump)] } }
      end

      # [command name, coverage] of every usable suite in a resultset.
      def entries(resultset, ignore_timeout)
        usable = ignore_timeout ? resultset : resultset.select { |_name, data| fresh?(data) }
        usable.map { |name, data| [name, ResultAdapter.call(data.fetch('coverage'))] }
      end

      def fresh?(data) = Time.now - Time.at(data.fetch('timestamp')) < ::SimpleCov.merge_timeout

      def build_result(entries)
        return if entries.empty?

        names = entries.map(&:first).reject(&:empty?)
        coverage = entries.size == 1 ? entries.first.last : Combine::ResultsCombiner.combine(*entries.map(&:last))
        Result.new(coverage, command_name: names.sort.join(', '))
      end

      def read_file(path) = File.exist?(path) ? File.read(path) : nil

      def parse_json(content)
        return {} if content.nil? || content.strip.empty?

        JSON.parse(content) || {}
      rescue JSON::ParserError
        warn '[SimpleCov]: Warning! Parsing JSON content of resultset file failed'
        {}
      end
    end
  end
end
