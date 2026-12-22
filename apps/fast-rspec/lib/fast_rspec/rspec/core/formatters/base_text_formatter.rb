# frozen_string_literal: true

require_relative 'base_formatter'

module RSpec
  module Core
    module Formatters
      # The failures, pending examples and summary printed by all formatters for people.
      class BaseTextFormatter < BaseFormatter
        Formatters.register self, :message, :dump_summary, :dump_failures, :dump_pending, :seed

        def message(notification)
          output.puts notification.message
        end

        def dump_failures(notification)
          output.puts notification.fully_formatted_failed_examples if notification.failure_notifications.any?
        end

        def dump_summary(summary)
          output.puts summary.fully_formatted
        end

        def dump_pending(notification)
          output.puts notification.fully_formatted_pending_examples if notification.pending_examples.any?
        end

        def seed(notification)
          output.puts notification.fully_formatted if notification.seed_used?
        end

        def close(_notification)
          return if output.closed?

          output.puts
          output.flush
        end
      end
    end
  end
end
