# frozen_string_literal: true

require_relative 'base_text_formatter'
require_relative 'console_codes'

module RSpec
  module Core
    module Formatters
      # One character per example.
      class ProgressFormatter < BaseTextFormatter
        Formatters.register self, :example_passed, :example_pending, :example_failed, :start_dump

        def example_passed(_notification)
          output.print dot
        end

        def example_pending(_notification)
          output.print ConsoleCodes.wrap('*', :pending)
        end

        def example_failed(_notification)
          output.print ConsoleCodes.wrap('F', :failure)
        end

        def start_dump(_notification)
          output.puts
        end

        private

        # The same one until a color is configured: finding out whether to use them asks the terminal.
        def dot
          config = RSpec.configuration
          return @dot if @color == config.success_color && @color_mode == config.color_mode

          @color = config.success_color
          @color_mode = config.color_mode
          @dot = ConsoleCodes.wrap('.', :success)
        end
      end
    end
  end
end
