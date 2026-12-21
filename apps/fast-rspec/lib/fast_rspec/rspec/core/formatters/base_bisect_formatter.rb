# frozen_string_literal: true

require 'fast_rspec/rspec/core/bisect/utilities'

module RSpec
  module Core
    module Formatters
      # Collects the ids a bisect needs. Subclasses implement `notify_results`.
      class BaseBisectFormatter
        def self.inherited(formatter)
          super
          Formatters.register formatter, :start_dump, :example_failed, :example_finished
        end

        def initialize(expected_failures)
          @all_example_ids = []
          @failed_example_ids = []
          @remaining_failures = expected_failures
        end

        def example_failed(notification)
          @failed_example_ids << notification.example.id
        end

        # Ends the run once its answer is known: an expected failure passed, or all have failed.
        def example_finished(notification)
          example = notification.example
          @all_example_ids << example.id
          return unless @remaining_failures.include?(example.id)

          @remaining_failures.delete(example.id)
          return if example.execution_result.status == :failed && @remaining_failures.any?

          RSpec.world.wants_to_quit = true
        end

        def start_dump(_notification)
          notify_results(Bisect::ExampleSetDescriptor.new(@all_example_ids, @failed_example_ids))
        end
      end
    end
  end
end
