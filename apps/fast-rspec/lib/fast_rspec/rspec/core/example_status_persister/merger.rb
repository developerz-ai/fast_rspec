# frozen_string_literal: true

module RSpec
  module Core
    # Combines the statuses of this run with those already in the file.
    class ExampleStatusMerger
      def self.merge(this_run, from_previous_runs)
        new(this_run, from_previous_runs).merge
      end

      def initialize(this_run, from_previous_runs)
        @this_run = by_id(this_run)
        @previous = by_id(from_previous_runs)
      end

      def merge
        remaining = @previous.select { |id, _example| @this_run.key?(id) || may_still_exist?(id) }
        merged = @this_run.merge(remaining) do |_id, new, old|
          new.fetch(:status) == Configuration::UNKNOWN_STATUS ? old : new
        end
        merged.values.sort_by { |example| sort_key(example.fetch(:example_id)) }
      end

      private

      def by_id(examples)
        examples.to_h { |example| [example.fetch(:example_id), example] }
      end

      # An example is gone when its file was loaded without defining it, or is gone itself.
      def may_still_exist?(id)
        file = file_of(id)
        !loaded_files.key?(file) && file_exists?(file)
      end

      def loaded_files
        @loaded_files ||= @this_run.to_h { |id, _example| [file_of(id), true] }
      end

      def file_exists?(file)
        @file_exists ||= {}
        @file_exists.fetch(file) { @file_exists[file] = File.exist?(file) }
      end

      def file_of(id) = id.split('[').first

      def sort_key(id)
        file, scoped_id = Example.parse_id(id)
        [file, *scoped_id.split(':').map { |index| Integer(index, 10) }]
      end
    end
  end
end
