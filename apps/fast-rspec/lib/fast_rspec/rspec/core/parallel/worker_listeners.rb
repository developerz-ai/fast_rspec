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

        def register(...)
          @reporter ||= Reporter.new(@configuration)
          @reporter.register_listener(...)
        end

        def tell(event, subject)
          @reporter&.public_send(event, subject)
        end
      end
    end
  end
end
