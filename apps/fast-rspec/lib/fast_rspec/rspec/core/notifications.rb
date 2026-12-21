# frozen_string_literal: true

require_relative 'formatters/console_codes'
require_relative 'formatters/helpers'
require_relative 'shell_escape'

module RSpec
  module Core
    # The objects formatters receive. Everything here may be used by third-party formatters.
    module Notifications
      # A colorizer that adds no color.
      module NullColorizer
        module_function

        def wrap(line, _code_or_symbol) = line
      end

      # Sent before the first example.
      StartNotification = Struct.new(:count, :load_time) # rubocop:disable Lint/StructNewOverride -- upstream's name

      GroupNotification = Struct.new(:group)

      MessageNotification = Struct.new(:message)

      SeedNotification = Struct.new(:seed, :used) do
        def seed_used? = used ? true : false

        def fully_formatted = "\nRandomized with seed #{seed}\n"

        private :used
      end

      DeprecationNotification = Struct.new(:deprecated, :message, :replacement, :call_site) do
        private_class_method :new

        def self.from_hash(data)
          new(*data.values_at(:deprecated, :message, :replacement, :call_site))
        end
      end

      # For events that carry no data.
      class NullNotification # rubocop:disable Lint/EmptyClass -- only its identity matters
      end

      # For events sent with `reporter.publish`; responds to the keys of the published hash.
      class CustomNotification < Struct
        def self.for(options = {})
          return NullNotification if options.empty?

          new(*options.keys).new(*options.values)
        end
      end
    end
  end
end

require_relative 'notifications/example'
require_relative 'notifications/examples'
require_relative 'notifications/summary'
require_relative 'notifications/profile'
