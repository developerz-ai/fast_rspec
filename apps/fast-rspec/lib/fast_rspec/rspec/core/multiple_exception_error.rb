# frozen_string_literal: true

module RSpec
  module Core
    # Several failures of one example, e.g. its own and that of an `after` hook.
    class MultipleExceptionError < StandardError
      # Shared with rspec-expectations' error for `aggregate_failures`.
      module InterfaceTag
        # @private
        def self.for(exception)
          exception.is_a?(self) ? exception : MultipleExceptionError.new(exception)
        end

        def add(exception)
          # That a pending example passed is meaningless once something else has failed.
          return if exception.is_a?(Pending::PendingExampleFixedError)
          return if exception.equal?(self)

          all_exceptions << exception
          (exception.class.name.to_s.include?('RSpec') ? failures : other_errors) << exception
        end
      end

      include InterfaceTag

      attr_reader :failures, :other_errors, :all_exceptions, :aggregation_metadata, :aggregation_block_label

      def initialize(*exceptions)
        super()
        @failures = []
        @other_errors = []
        @all_exceptions = []
        @aggregation_metadata = { hide_backtrace: true }
        @aggregation_block_label = nil
        exceptions.each { |exception| add(exception) }
      end

      def message = all_exceptions.map(&:message).join("\n\n")

      def summary = "Got #{exception_count_description}"

      def exception_count_description
        counts = [Formatters::Helpers.pluralize(failures.size, 'failure')]
        counts << Formatters::Helpers.pluralize(other_errors.size, 'other error') if other_errors.any?
        counts.join(' and ')
      end
    end
  end
end
