# frozen_string_literal: true

require 'fast_rspec/rspec/support/directory_maker'

module RSpec
  module Core
    # Keeps the status of every example in a file, for `--only-failures`. A run updates the
    # examples it knows about and leaves the others as they are.
    class ExampleStatusPersister
      def self.load_from(file_name)
        return [] unless File.exist?(file_name)

        ExampleStatusParser.parse(File.read(file_name))
      end

      def self.persist(examples, file_name)
        new(examples, file_name).persist
      end

      def initialize(examples, file_name)
        @examples = examples
        @file_name = file_name
      end

      def persist
        RSpec::Support::DirectoryMaker.mkdir_p(File.dirname(@file_name))
        File.open(@file_name, File::RDWR | File::CREAT) do |file|
          file.flock(File::LOCK_EX) # other runs may be finishing at the same time
          previous_runs = file.read
          file.rewind
          file.write(dump_statuses(previous_runs))
          file.flush
          file.truncate(file.pos)
        end
      end

      private

      def dump_statuses(unparsed_previous_runs)
        previous = ExampleStatusParser.parse(unparsed_previous_runs)
        ExampleStatusDumper.dump(ExampleStatusMerger.merge(this_run, previous))
      end

      def this_run
        @examples.map do |example|
          result = example.execution_result
          {
            example_id: example.id,
            status: (result.status || Configuration::UNKNOWN_STATUS).to_s,
            run_time: result.run_time ? Formatters::Helpers.format_duration(result.run_time) : ''
          }
        end
      end
    end
  end
end

require_relative 'example_status_persister/merger'
require_relative 'example_status_persister/table'
