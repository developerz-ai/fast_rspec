# frozen_string_literal: true

module FastRspec
  module Runner
    # What a parallel run with failures ends with, in a few lines for people.
    module Aftermath
      # Has to be true whatever the reason was, which only a person can find out.
      REASONS = 'They share a file, a port or other state with other tests, or fail by chance. ' \
                'FAST_RSPEC_WORKERS=1 runs the suite serially.'

      # Above a command that runs these units once more, in one process. The first of what had passed alone:
      CLASHED = 'The command repeats what the worker of the first one had run. If it passes, tests in other workers ' \
                'were involved; if it fails, tests that ran before it.'
      # A failure that nothing has been compared with:
      UNCONFIRMED = 'The command repeats what the worker of the first failure had run. If it passes, tests in other ' \
                    'workers were involved. FAST_RSPEC_WORKERS=1 runs the suite serially.'

      # A failure that came back alone, but may not do so in a run that draws other numbers:
      RANDOM = 'The first failure has used random numbers. The command draws the same ones again.'

      # After that command has passed.
      PASSED = 'Passed without the other workers: what failed shares a file, a port or other state with tests ' \
               'that ran at the same time. FAST_RSPEC_WORKERS=1 runs the suite serially.'

      WIDTH = 160

      class << self
        # About the units that failed at first and then passed. The block returns the line that repeats some units,
        # which says nothing new about one that its worker had run first: alone, that has passed by now.
        def clashes(verdicts)
          return [] if verdicts.clashes.empty?

          later = ', and will run last from now on' if verdicts.remembered?
          ran = verdicts.clashes.first.ran
          ["Failed with other tests around, passed alone#{later}:",
           *verdicts.clashes.map { |clash| "  #{clash.id}: #{clash.failure}" }, REASONS,
           *keep(verdicts.directory_to_keep), *([CLASHED, yield(ran)] if ran.size > 1)]
        end

        # About the first failure, the last of the units that its worker `ran`. Of one that came back when it ran
        # alone the summary says all there is to say: other tests had nothing to do with it. Unless it was `random`,
        # that is had numbers which the framework's own command would not repeat.
        def first_failure(verdicts, ran, random: false)
          return [UNCONFIRMED, yield(ran)] unless verdicts.confirmed?(ran.last)

          [*others(verdicts.unconfirmed), *([RANDOM, yield(ran)] if random)]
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

        # The next run would have them run last, and does not know of them.
        def keep(directory)
          return unless directory

          "If CI keeps #{directory} from run to run, they run last from then on: " \
            "#{Timings::GUIDE}#keep-what-a-run-has-learned"
        end

        def others(count)
          return if count.zero?

          "#{count} more #{count == 1 ? 'group or class' : 'groups or classes'} failed and did not run again, alone. " \
            'What passes with FAST_RSPEC_WORKERS=1 had to do with tests in other workers.'
        end

        # Messages may be of any encoding, or bytes that somebody has read.
        def utf8(text)
          text = text.dup.force_encoding(Encoding::UTF_8) if text.encoding == Encoding::BINARY
          text.encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
        end
      end
    end
  end
end
