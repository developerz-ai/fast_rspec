# frozen_string_literal: true

module FastRspec
  module Runner
    # What a parallel run with failures ends with, in a few lines for people.
    module Aftermath
      # Has to be true whatever the reason was, which only a person can find out.
      REASONS = 'They share a file, a port or other state with those, depend on what runs before them, or fail by ' \
                'chance. FAST_RSPEC_WORKERS=1 runs the suite serially.'

      CONFIRMED = 'The first failure came back when it ran alone. Passes with FAST_RSPEC_WORKERS=1, a serial run? ' \
                  'Then it needs what earlier tests leave behind.'

      WIDTH = 160

      class << self
        # About the units that failed at first and then passed. `command` repeats what the worker of
        # the first of them had run.
        def clashes(verdicts, command)
          later = ', and will run last from now on' if verdicts.remembered?
          ["Failed with other tests around, passed alone#{later}:",
           *verdicts.clashes.map { |clash| "  #{clash.id}: #{clash.failure}" }, REASONS, command]
        end

        # On what basis the first failure is one. `otherwise` is what to say if it had no second run.
        def hint(verdicts, unit, otherwise)
          confirmed = verdicts&.confirmed?(unit)
          text = confirmed ? CONFIRMED : otherwise
          return text if verdicts.nil? || verdicts.unconfirmed.zero?

          "#{text} #{verdicts.unconfirmed} #{'more ' if confirmed}groups or classes failed and did not run again."
        end

        # As much of a message as fits in a line.
        def line(text)
          line = text.scrub.split.join(' ')
          line.size > WIDTH ? "#{line[0, WIDTH]}..." : line
        end
      end
    end
  end
end
