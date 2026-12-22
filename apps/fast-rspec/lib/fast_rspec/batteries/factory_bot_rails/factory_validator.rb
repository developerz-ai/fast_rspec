# frozen_string_literal: true

module FactoryBotRails
  # Hands every compiled factory to the app's validators (`validate!(payload)`).
  class FactoryValidator
    def initialize(validators = [])
      @validators = Array(validators)
    end

    def add_validator(validator) = @validators << validator

    # Always subscribed: validators may be added after boot.
    def run
      ::ActiveSupport::Notifications.subscribe('factory_bot.compile_factory') do |event|
        @validators.each { |validator| validator.validate!(event.payload) }
      end
    end
  end
end
