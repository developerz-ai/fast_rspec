# frozen_string_literal: true

module RSpec
  module Core
    class Configuration
      # How examples fared last time, for `--only-failures` and `--next-failure`.
      module ExampleStatuses
        UNKNOWN_STATUS = 'unknown'
        FAILED_STATUS = 'failed'
        PASSED_STATUS = 'passed'
        PENDING_STATUS = 'pending'
        VALID_STATUSES = [UNKNOWN_STATUS, FAILED_STATUS, PASSED_STATUS, PENDING_STATUS].freeze

        def self.included(configuration)
          configuration.class_exec do
            define_reader :example_status_persistence_file_path
            define_reader :only_failures
            define_predicate :only_failures
          end
        end

        def example_status_persistence_file_path=(value)
          @example_status_persistence_file_path = value
          forget_example_statuses
        end

        # @private
        def only_failures_but_not_configured?
          only_failures? && !example_status_persistence_file_path
        end

        # @private
        # Status by example id, "unknown" for ids that are not in the file.
        def last_run_statuses
          @last_run_statuses ||= load_example_statuses
        end

        # @private
        def spec_files_with_failures
          @spec_files_with_failures ||= last_run_statuses.filter_map do |id, status|
            Example.parse_id(id).first if status == FAILED_STATUS
          end.uniq
        end

        private

        def forget_example_statuses
          @last_run_statuses = @spec_files_with_failures = nil
        end

        def load_example_statuses
          statuses = Hash.new(UNKNOWN_STATUS)
          path = example_status_persistence_file_path
          return statuses unless path

          ExampleStatusPersister.load_from(path).each do |example|
            status = example[:status]
            statuses[example.fetch(:example_id)] = VALID_STATUSES.include?(status) ? status : UNKNOWN_STATUS
          end
          statuses
        rescue SystemCallError => e
          warn_about_unreadable_statuses(path, e)
          statuses
        end

        def warn_about_unreadable_statuses(path, error)
          RSpec.warning "Could not read from #{path.inspect} (configured as " \
                        '`config.example_status_persistence_file_path`) due to a system error: ' \
                        "#{error.inspect}. Please check that the config option is set to an accessible, " \
                        'valid file path', call_site: nil
        end

        def only_files_with_failures(files)
          relative = files.map { |file| Metadata.relative_path(File.expand_path(file)) }
          failed = relative & spec_files_with_failures
          failed.empty? ? files : failed
        end
      end
    end
  end
end
