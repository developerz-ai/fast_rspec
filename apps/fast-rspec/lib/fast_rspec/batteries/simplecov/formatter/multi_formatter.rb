# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/formatter'

module SimpleCov
  module Formatter
    # Runs several formatters; one that fails does not stop the others.
    class MultiFormatter
      module InstanceMethods
        def format(result)
          formatters.map do |formatter|
            Formatter.format(formatter, result)
          rescue StandardError => e
            warn "Formatter #{formatter} failed with #{e.class}: #{e.message} (#{e.backtrace&.first})"
            nil
          end
        end
      end

      # Returns a formatter class, since that is what SimpleCov.formatter holds.
      def self.new(formatters = nil)
        list = Array(formatters)
        Class.new do
          include InstanceMethods

          define_method(:formatters) { list }
        end
      end

      def self.[](*formatters)
        Deprecation.warn('::[] is deprecated. Use ::new instead.')
        new(formatters)
      end
    end
  end
end
