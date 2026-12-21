# frozen_string_literal: true

module FastRspec
  module Runner
    # Process lifecycle hooks. Isolation, batteries and wiring register here so the pools
    # never learn what a database or a browser is.
    module Hooks
      EVENTS = %i[before_fork worker_boot worker_exit].freeze
      @hooks = EVENTS.to_h { |event| [event, {}] }

      class << self
        # `key` makes registration idempotent: the same key replaces its earlier hook.
        def on(event, key, &block)
          @hooks.fetch(event)[key] = block
        end

        def off(event, key) = @hooks.fetch(event).delete(key)

        def run(event, *) = @hooks.fetch(event).each_value { |hook| hook.call(*) }
      end
    end
  end
end
