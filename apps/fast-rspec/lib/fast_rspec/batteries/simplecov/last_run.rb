# frozen_string_literal: true

require 'json'
require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # The percentages of the last successful run, which maximum_coverage_drop compares against.
  module LastRun
    class << self
      def last_run_path = File.join(::SimpleCov.coverage_path, '.last_run.json')

      def read
        return unless File.exist?(last_run_path)

        json = File.read(last_run_path)
        JSON.parse(json, symbolize_names: true) unless json.strip.empty?
      end

      def write(json)
        File.write(last_run_path, "#{JSON.pretty_generate(json)}\n")
      end
    end
  end
end
