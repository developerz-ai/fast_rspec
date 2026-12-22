# frozen_string_literal: true

require 'stringio'
require_relative 'helpers'

module RSpec
  module Core
    module Formatters
      # A convenient base for formatters; none is required to use it.
      class BaseFormatter
        Formatters.register self, :start, :example_group_started, :close

        attr_accessor :example_group
        attr_reader :output

        def initialize(output)
          @output = output || StringIO.new
          @example_group = nil
        end

        # Output is synced while running, so that progress is visible and interleaves
        # correctly with what the examples print.
        def start(notification)
          @example_count = notification.count
          return unless output.respond_to?(:sync=)

          @old_sync = output.sync
          output.sync = true
        end

        def example_group_started(notification)
          @example_group = notification.group
        end

        def close(_notification)
          restore_sync_output
        end

        private

        def restore_sync_output
          output.sync = @old_sync if output.respond_to?(:sync=) && !output.closed?
        end
      end
    end
  end
end
