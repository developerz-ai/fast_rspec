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

        # About workers whose share the others do. The reason is given once.
        def excused(ids, reason)
          who = ids.one? ? "worker #{ids.first} runs" : "workers #{ids.sort.join(', ')} run"
          return "#{who} no tests either" unless reason

          "#{who} no tests, as the suite could not be set up there, beside or after the others. #{line(reason)}"
        end

        # Where nobody is left for `count` units, as what the suite does first has failed in a new worker.
        def not_set_up(reason, count, again:)
          lost = again ? 'failures count without a second run' : "#{count} classes or groups have not run"
          "#{lost}, as the suite could not be set up in one more process with the TEST_ENV_NUMBER of one before it. " +
            line(reason)
        end

        # What the way in which a worker died says about the reason.
        def cause(status)
          return ', perhaps killed by the system for want of memory' if status.termsig == Signal.list['KILL']

          ', as a test closed its connection to the parent process' if status.exitstatus == Worker::DISCONNECTED
        end

        # A test by its whole name, however long, and what it failed with.
        def named(test, message) = "#{utf8(test).split.join(' ')} #{line(message)}"

        # As much of a message as fits in a line.
        def line(text)
          line = utf8(text).split.join(' ')
          line.size > WIDTH ? "#{line[0, WIDTH]}..." : line
        end

        private

        # Messages may be of any encoding, or bytes that somebody has read.
        def utf8(text)
          text = text.dup.force_encoding(Encoding::UTF_8) if text.encoding == Encoding::BINARY
          text.encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
        end
      end
    end
  end
end
