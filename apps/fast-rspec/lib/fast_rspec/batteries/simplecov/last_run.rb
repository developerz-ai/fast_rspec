# frozen_string_literal: true

require 'json'
require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # The percentages of the last successful run, which maximum_coverage_drop compares against.
  module LastRun
    class << self
      def last_run_path = File.join(::SimpleCov.coverage_path, '.last_run.json')

      def read
        json = File.exist?(last_run_path) ? File.read(last_run_path, encoding: Encoding::UTF_8) : ''
        return if json.strip.empty?

        last_run = JSON.parse(json, symbolize_names: true)
        last_run.is_a?(Hash) ? last_run : invalid
      rescue JSON::ParserError
        invalid
      end

      def write(json)
        AtomicFile.write(last_run_path, "#{JSON.pretty_generate(json)}\n")
      end

      private

      def invalid
        warn '[SimpleCov]: Warning! Parsing JSON content of .last_run.json failed, ignoring the previous run'
      end
    end
  end
end
