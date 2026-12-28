# frozen_string_literal: true

require 'json'
require 'time'
require 'fast_rspec/batteries/simplecov/formatter/base'

module SimpleCov
  module Formatter
    # Writes coverage/coverage.json.
    class JSONFormatter < Base
      autoload :Document, 'fast_rspec/batteries/simplecov/formatter/json/document'
      autoload :Errors,   'fast_rspec/batteries/simplecov/formatter/json/errors'

      FILENAME = 'coverage.json'

      # The Hash that becomes the file.
      def self.build_hash(result, include_source: ::SimpleCov.source_in_json)
        Document.new(result, include_source: include_source).to_h
      end

      # For every formatter that leaves the file beside its own.
      def self.write(result, directory)
        path = File.join(directory, FILENAME)
        warn_about_overwriting(path, result)
        AtomicFile.write(path, JSON.pretty_generate(build_hash(result)))
      end

      # Another run that ended while this one was going has written its report here.
      def self.warn_about_overwriting(path, result)
        started = ::SimpleCov.process_start_time
        # Spares reading an old report, which can be large. File times lag milliseconds behind Time.now.
        return unless started && File.exist?(path) && File.mtime(path) > started - 1

        meta = JSON.parse(File.read(path, encoding: Encoding::UTF_8)).fetch('meta')
        written = Time.iso8601(meta.fetch('timestamp'))
        return if written <= started || meta['command_name'] == result.command_name

        warn "simplecov: #{path} was written at #{written.iso8601} — after this process started at " \
             "#{started.iso8601}. Overwriting likely loses coverage data from a concurrent test run. For parallel " \
             'test setups, use SimpleCov::ResultMerger or run a single collation step after all workers finish.'
      rescue JSON::ParserError, KeyError, TypeError, NoMethodError, ArgumentError
        nil # not one of our reports
      end
      private_class_method :warn_about_overwriting

      def format(result)
        JSONFormatter.write(result, output_path)
        emit_status(result)
      end

      private

      def message_prefix = 'JSON '

      def entry_point_filename = FILENAME
    end
  end
end
