# frozen_string_literal: true

module FactoryBot
  # ActiveSupport::Notifications events, emitted only when someone subscribed to them.
  module Instrumentation
    BEFORE_RUN = 'factory_bot.before_run_factory'
    RUN = 'factory_bot.run_factory'
    COMPILE = 'factory_bot.compile_factory'

    module_function

    def run_listeners? = listening?(RUN) || listening?(BEFORE_RUN)

    def run(payload, &)
      ::ActiveSupport::Notifications.instrument(BEFORE_RUN, payload)
      ::ActiveSupport::Notifications.instrument(RUN, payload, &)
    end

    def compiled(definition, klass)
      return unless listening?(COMPILE)

      ::ActiveSupport::Notifications.instrument(
        COMPILE,
        name: definition.name, attributes: definition.declarations.attributes,
        traits: definition.defined_traits, class: klass || definition.klass
      )
    end

    def listening?(event)
      defined?(::ActiveSupport::Notifications) && ::ActiveSupport::Notifications.notifier.listening?(event)
    end
  end
end
