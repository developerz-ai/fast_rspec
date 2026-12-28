# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'monitor'
require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # Keeps the results of several test suites in coverage/.resultset.json and merges them.
  module ResultMerger
    LOCK = Monitor.new
    private_constant :LOCK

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
        build_result(file_paths.flat_map { |path| usable(parse_json(read_file(path)), ignore_timeout).to_a })
      end

      # Everything stored within merge_timeout; nil when there is nothing.
      def merged_result = build_result(usable(read_resultset, false).to_a)

      def read_resultset
        content = synchronize_resultset { read_file(resultset_path) }
        parse_json(content)
      end

      # Replaces this suite's entry of an earlier run. What another worker of this run has stored under the
      # same name is added to. As in simplecov 1.3.2, so is what any other process has since this one began:
      # it may be a subprocess, which has a run id of its own. Two runs side by side look just like that.
      def store_result(result)
        synchronize_resultset do
          command_name, data = result.to_hash.first
          next unless data # no result, nothing to store

          resultset = read_resultset
          known = resultset[command_name]
          data = joined(known, data) if known && (of_this_run?(known, data['run_id']) || known['timestamp'] > started)
          AtomicFile.write(resultset_path, "#{JSON.generate(resultset.merge(command_name => printable(data)))}\n")
        end
        true
      end

      # A result as .resultset.json has it.
      def printable_resultset(result) = result.to_hash.transform_values { |data| printable(data) }

      # Holds the file lock that other processes wait for. Nested calls just run.
      def synchronize_resultset
        return yield if LOCK.mon_owned?

        LOCK.synchronize do
          FileUtils.mkdir_p(::SimpleCov.coverage_path)
          File.open(resultset_writelock, 'w+') do |lock|
            lock.flock(File::LOCK_EX)
            yield
          end
        end
      end

      # How many workers of this run have stored a result. As in simplecov 1.3.2, workers with one command
      # name share an entry, which has the id of the last one, so they count as one.
      def workers_seen
        entries = read_resultset.select { |_name, data| of_this_run?(data, RunIdentity.current) }
        entries.map { |name, data| data['worker_id'].to_s.empty? ? [name] : data['worker_id'].to_s }.uniq.size
      end

      private

      # Without a run id, or with one that repeats, the time has to tell.
      def of_this_run?(data, run_id)
        return false if data['run_id'] && data['run_id'] != run_id

        (data['run_id'] && RunIdentity.authoritative?) || data['timestamp'] >= started
      end

      # A process that only merges has started nothing, and what it finds is all from before.
      def started = ::SimpleCov.process_start_time&.to_f || Float::INFINITY

      def joined(known, data)
        tracked = [known, data].flat_map { |entry| entry['tracked_files'] || [] }.uniq
        coverage = Combine::ResultsCombiner.combine(stored(known), data['coverage'])
        joined = data.merge('coverage' => coverage)
        joined['tracked_files'] = tracked if tracked.any?
        joined
      end

      # Before 0.18 a file's coverage was its lines.
      def stored(data)
        data['coverage'].transform_values { |modes| modes.is_a?(Array) ? { 'lines' => modes } : modes }
      end

      # JSON would turn the branch keys into the same strings, more slowly.
      def printable(data)
        { **data, 'coverage' => data.fetch('coverage').transform_values { |modes| printable_branches(modes) } }
      end

      def printable_branches(modes)
        return modes unless modes['branches']

        dump = SourceFile::KeyParser.method(:dump_branch)
        { **modes, 'branches' => modes['branches'].to_h { |key, arms| [dump.call(key), arms.transform_keys(&dump)] } }
      end

      def usable(resultset, ignore_timeout)
        return resultset if ignore_timeout

        fresh, expired = resultset.partition { |_name, data| fresh?(data) }
        warn_about_expired(expired.map(&:first).sort) if expired.any?
        fresh
      end

      def fresh?(data) = Time.now.to_f - data.fetch('timestamp') < ::SimpleCov.merge_timeout

      def warn_about_expired(names)
        return unless ::SimpleCov.print_errors

        warn "[SimpleCov]: Excluded #{names.size} result(s) older than merge_timeout (#{::SimpleCov.merge_timeout}s) " \
             "from the merged report: #{names.join(', ')}. Increase SimpleCov.merge_timeout to include them."
      end

      # +entries+: [command name, data] pairs.
      def build_result(entries)
        return if entries.empty?

        names = entries.map(&:first).reject(&:empty?).uniq.sort
        coverage = Combine::ResultsCombiner.combine(*entries.map { |_name, data| stored(data) })
        tracked = entries.flat_map { |_name, data| data['tracked_files'] || [] }.uniq
        unloaded = unloaded_files(tracked, coverage)
        result = Result.new(coverage.merge(unloaded), command_name: names.join(', '), tracked_files: tracked,
                                                      not_loaded_files: unloaded.keys, report: true)
        result.command_names = names
        result
      end

      def unloaded_files(tracked, coverage)
        modes = coverage.empty? ? UnloadedFiles.enabled_modes : coverage.each_value.flat_map(&:keys).uniq
        UnloadedFiles.simulate(tracked - coverage.keys, modes)
      end

      def read_file(path) = File.exist?(path) ? File.read(path, encoding: Encoding::UTF_8) : nil

      def parse_json(content)
        return {} if content.nil? || content.strip.empty?

        resultset = JSON.parse(content) || {}
        resultset.is_a?(Hash) ? without_malformed(resultset) : unreadable
      rescue JSON::ParserError
        unreadable
      end

      def without_malformed(resultset)
        valid, malformed = resultset.partition do |_name, data|
          data.is_a?(Hash) && data['timestamp'].is_a?(Numeric) && data['coverage'].is_a?(Hash)
        end
        return resultset if malformed.empty?

        warn '[SimpleCov]: Warning! Ignoring malformed resultset entries: ' \
             "#{malformed.map(&:first).sort.join(', ')}"
        valid.to_h
      end

      def unreadable
        warn '[SimpleCov]: Warning! Parsing JSON content of resultset file failed'
        {}
      end
    end
  end
end
