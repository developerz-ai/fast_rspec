# frozen_string_literal: true

require_relative 'base_formatter'

module RSpec
  module Core
    module Formatters
      # `file:line:description` of each failure, a format editors can jump from.
      class FailureListFormatter < BaseFormatter
        Formatters.register self, :example_failed, :dump_profile, :message

        def example_failed(failure)
          output.puts "#{failure.example.location}:#{failure.example.description}"
        end

        # Handled, and thereby kept out of the list.
        def dump_profile(_profile); end
        def message(_message); end
      end
    end
  end
end
