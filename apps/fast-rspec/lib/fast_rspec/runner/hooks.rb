# frozen_string_literal: true

module FastRspec
  module Runner
    # Process lifecycle hooks. Isolation, batteries and wiring register here so the pools
    # never learn what a database or a browser is.
    #
    #   before_fork   in the parent, once, before the first worker: prepare and warm things up;
    #                 gets the number of workers, and the seconds that a step may take which only spares
    #                 them work
    #   each_fork     in the parent, right before every fork, replacements for dead workers
    #                 included: close sockets a child must not share
    #   worker_boot   in the worker, before its first unit; gets the worker id
    #   unit_end      in a forked worker, after each unit, whether or not it came to its end
    #   worker_exit   in the worker, after its last unit; gets the worker id
    #   worker_lost   in the parent, for a worker process that was killed, has ended with an error or did not
    #                 get through its exit handlers, and so may have left something; gets the worker id
    module Hooks
      EVENTS = %i[before_fork each_fork worker_boot unit_end worker_exit worker_lost].freeze
      @hooks = EVENTS.to_h { |event| [event, {}] }

      class << self
        # `key` makes registration idempotent: the same key replaces its earlier hook.
        def on(event, key, &block)
          @hooks.fetch(event)[key] = block
        end

        def off(event, key) = @hooks.fetch(event).delete(key)

        # Leaving goes in reverse: what was set up last may still use what was there before it.
        def run(event, *arguments)
          hooks = @hooks.fetch(event).values
          hooks.reverse! if event == :worker_exit
          hooks.each { |hook| hook.call(*accepted(hook, arguments)) }
        end

        private

        # A lambda or a method insists on its number of arguments, and an event may have got more of them since.
        def accepted(hook, arguments)
          hook.lambda? && !hook.arity.negative? ? arguments.first(hook.arity) : arguments
        end
      end
    end
  end
end
