# frozen_string_literal: true

module RSpec
  module Core
    module Formatters
      # Prints messages when no other formatter does, so that load errors are never lost.
      class FallbackMessageFormatter
        Formatters.register self, :message

        attr_reader :output

        def initialize(output)
          @output = output
        end

        def message(notification)
          output.puts notification.message
        end
      end
    end
  end
end
