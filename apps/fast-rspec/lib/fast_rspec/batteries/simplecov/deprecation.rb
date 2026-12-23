# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # Says once per calling line what replaces an old name. `SimpleCov.deprecations :raise` makes it
  # an error, for a project that has moved to the new names and wants to stay there.
  module Deprecation
    MODES = %i[warn raise].freeze
    INTERNAL = "#{__dir__}/".freeze
    private_constant :INTERNAL

    class << self
      def mode = @mode ||= :warn

      def mode=(mode)
        raise ConfigurationError, "deprecations takes :warn or :raise, got #{mode.inspect}" unless MODES.include?(mode)

        @mode = mode
      end

      def warn(message, location: caller_location)
        raise ConfigurationError, message if mode == :raise
        return unless emitted.add?(location || message)

        Kernel.warn("#{"#{location}: " if location}[DEPRECATION] #{message}")
      end

      def replaced(name, replacement)
        warn("`SimpleCov.#{name}` is deprecated. Replace with #{replacement}.")
      end

      # The line of the project that used the old name.
      def caller_location
        caller_locations(1).find { |frame| !frame.absolute_path&.start_with?(INTERNAL) }&.to_s
      end

      # The places that have been told.
      def emitted = @emitted ||= Set.new

      def reset!
        @mode = :warn
        @emitted = nil
      end
    end
  end
end
