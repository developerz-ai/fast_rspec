# frozen_string_literal: true

module RSpec
  module Core
    module Parallel
      # Listeners that code in a worker registered, say from a `before(:suite)` hook. The parent
      # does not know them, so they are told right there what their worker does.
      class WorkerListeners
        def initialize(configuration)
          @configuration = configuration
          @reporter = nil
        end

        # They have missed the start, as in a serial run, where `before(:suite)` comes after it.
        def register(...)
          @reporter ||= Reporter.new(@configuration).tap { |reporter| reporter.start(0) }
          @reporter.register_listener(...)
        end

        def none? = @reporter.nil?

        # Formatters that the block adds are the worker's own, too.
        def adopt_formatters
          known = @configuration.formatters
          yield
        ensure
          (@configuration.formatters - known).each do |formatter|
            register(formatter, *Formatters::Loader.notifications_for(formatter.class))
          end
        end

        # The end of the run, as far as this worker is concerned.
        def finish = @reporter&.finish

        def tell(event, subject)
          @reporter&.public_send(event, subject)
        end
      end
    end
  end
end
