# frozen_string_literal: true

require 'json'
require_relative 'base_formatter'

module RSpec
  module Core
    module Formatters
      # The whole run as one JSON document, written when the run is over.
      class JsonFormatter < BaseFormatter
        Formatters.register self, :message, :dump_summary, :dump_profile, :stop, :seed, :close

        attr_reader :output_hash

        def initialize(output)
          super
          @output_hash = { version: Version::STRING }
        end

        def message(notification)
          (@output_hash[:messages] ||= []) << notification.message
        end

        def dump_summary(summary)
          @output_hash[:summary] = {
            duration: summary.duration,
            example_count: summary.example_count,
            failure_count: summary.failure_count,
            pending_count: summary.pending_count,
            errors_outside_of_examples_count: summary.errors_outside_of_examples_count
          }
          @output_hash[:summary_line] = summary.totals_line
        end

        def stop(group_notification)
          @output_hash[:examples] = group_notification.notifications.map do |notification|
            hash = format_example(notification.example)
            exception = notification.example.exception
            hash[:exception] = format_exception(exception, notification) if exception
            hash
          end
        end

        def seed(notification)
          @output_hash[:seed] = notification.seed if notification.seed_used?
        end

        def close(_notification)
          output.write @output_hash.to_json
        end

        def dump_profile(profile)
          @output_hash[:profile] = {}
          dump_profile_slowest_examples(profile)
          dump_profile_slowest_example_groups(profile)
        end

        # @private
        def dump_profile_slowest_examples(profile)
          examples = profile.slowest_examples.map do |example|
            format_example(example).merge(run_time: example.execution_result.run_time)
          end
          @output_hash[:profile] = { examples: examples, slowest: profile.slow_duration, total: profile.duration }
        end

        # @private
        def dump_profile_slowest_example_groups(profile)
          groups = profile.slowest_groups.map { |location, group| group.merge(location: location) }
          (@output_hash[:profile] ||= {})[:groups] = groups
        end

        private

        def format_example(example)
          result = example.execution_result
          {
            id: example.id,
            description: example.description,
            full_description: example.full_description,
            status: result.status.to_s,
            file_path: example.metadata[:file_path],
            line_number: example.metadata[:line_number],
            run_time: result.run_time,
            pending_message: result.pending_message
          }
        end

        def format_exception(exception, notification)
          { class: exception.class.name, message: exception.message, backtrace: notification.formatted_backtrace }
        end
      end
    end
  end
end
