# frozen_string_literal: true

module FastRspec
  module Runner
    # Child side: pull an index, run that unit, answer with one message.
    class Worker
      # The exit status that says, in place of the wire, that a test has closed the wire.
      DISCONNECTED = 113

      # The signal that asks for a backtrace. By default a process ignores it, so one that comes when a test
      # has reset it does no harm, and hardly anybody has a use for it.
      WHERE = 'URG'

      # Seconds that a SIGINT from a terminal, which goes to every process, may be ahead of what the parent
      # has to say about it.
      AHEAD = 0.5

      def initialize(id, driver, wire, deferred: false, number: id)
        @id = id
        @number = number
        @driver = driver
        @wire = wire
        @deferred = deferred
        @pid = Process.pid
        @parent = Process.ppid
        @stopwatch = Stopwatch.new
      end

      def run
        Hooks.with_deferred_shutdown(@deferred) { run_until_shutdown }
      rescue Wire::Closed
        nil # the parent is gone; nobody is left to tell
      rescue Wire::Broken
        exit DISCONNECTED
      end

      # parallel_tests convention: the first worker is '', then '2', '3', …; `_sys`, `_sys_2`,
      # `_sys_3` if the project tells this run from another by `_sys`. With the second underscore
      # a run called `_1` stays clear of one called `_12`.
      def self.env_number(id)
        suffix = FastRspec.configuration.env_suffix
        return suffix if id.zero?

        suffix.empty? ? (id + 1).to_s : "#{suffix}_#{id + 1}"
      end

      private

      def run_until_shutdown
        finished = run_work
        return park if @deferred && (@fit || @booted || !finished)
        return shutdown unless finished

        exit false unless @fit # for the parent to clean up
        say_bye
      end

      def run_work
        catch do |tag|
          @way_out = tag # an object of its own, as tests throw symbols
          work if (@fit = boot)
          leave # what comes now is not to be cut off, and nothing would catch the `throw`
        rescue SignalException # in a hook of the suite, or between two units
          ignore_signals
          raise if @leaving || !told_to_leave?

          @leaving = true
          false
        end
      end

      def work
        while !@leaving && (index = @wire.read_index) && !Wire::WORDS.cover?(index)
          break if @stopping || interrupted_since? # it was given before that

          entitle(@driver.id(@driver.units[index]))
          serve(index)
          entitle('idle')
        end
      end

      def say_bye
        entitle('ending')
        @wire.send_message([:bye, shutdown])
      end

      def park
        entitle('parking')
        Hooks.run(:worker_park, @id)
        @wire.send_message([:parked])
        entitle('parked')
        say_bye if @wire.shutdown_granted?
      end

      # The parent's word is there before its signal. STOP does not count: units may still come before it.
      def interrupted_since? = @wire.word(0) == Wire::INTERRUPT

      # A SIGTERM for the whole group, as `timeout` sends it, reaches us as well as the parent, and maybe earlier than
      # what the parent has to say about it. On a busy machine that may take a while.
      def told_to_leave? = !copy? && @wire.told_to_leave?(Supervisor::LAST_SECONDS)

      # From here on such a signal must not cut off the hooks of the suite, or a server that they stop goes on running.
      def leave
        ignore_signals unless @leaving
        @leaving = true
      end

      # The parent waits for us, though not for long. If it is gone nobody else would end us.
      def ignore_signals = Termination.ignored_if { Process.ppid == @parent && told_to_leave? }

      # For `top` and `ps`, as Rails' workers do. The name of a unit may be any text, but a title ends at a NUL.
      def entitle(state) = Process.setproctitle("fast_rspec worker #{@id} - #{state.b.tr("\0", ' ')}")

      # The parent passes on what it gets, and says so. A SIGINT of which it says nothing comes from a test.
      # When it ends before its time, it has us leave: a `throw`, as no test can rescue it, while its
      # `ensure` blocks and `after` hooks run as they do after a signal.
      def interrupted
        return if @leaving

        case copy? ? nil : @wire.word(AHEAD)
        when Wire::LEAVE
          leave
          throw @way_out
        when Wire::INTERRUPT
          @stopping = true
          @driver.stop_early if @running
        else
          @driver.signalled if @running
        end
      end

      def boot
        trap('INT') { interrupted }
        entitle('starting')
        Machine.new.volunteer
        answers = answer_where
        _, seconds = @stopwatch.time { set_up }
        @wire.send_message([:ready, answers, seconds])
        true
      rescue Unfit => e
        @wire.send_message([:unfit, e.message, e.payload])
        leave # by way of its own hooks, like one that has done its work
      rescue SignalException
        raise # what it means is not known yet
      rescue Exception => e # rubocop:disable Lint/RescueException -- reported by the parent
        leave # the parent will have all workers leave as soon as it knows
        # Ours say what to do about them; where they were raised would only bury that.
        reason = e.is_a?(FastRspec::Error) ? e.message : "#{e.class}: #{e.message}\n#{Array(e.backtrace).join("\n")}"
        @wire.send_message([:fatal, reason])
        false
      end

      def set_up
        Runner.enter_worker(@id)
        ENV['TEST_ENV_NUMBER'] = self.class.env_number(@number)
        # A suite that a test runs in a process of its own must not start as many workers again.
        ENV['FAST_RSPEC_WORKERS'] = '1'
        Hooks.run(:worker_boot, @id)
        @booted = true
        @driver.boot(@id)
      end

      # Unless the suite has a handler of its own. While a unit runs nobody else writes to the wire.
      def answer_where
        previous = trap(WHERE) do
          @wire.send_message([:trace, @driver.test_on(Thread.current), caller]) if @running && !copy?
        end
        return true unless previous.respond_to?(:call)

        trap(WHERE, previous)
        false
      end

      def serve(index)
        notes = Notes.new(first: !@opened)
        @opened = true
        payload, seconds = @stopwatch.time { running { @driver.call(@driver.units[index], notes) } }
        end_copy
      rescue Exception => e # rubocop:disable Lint/RescueException -- reported by the parent
        raise if copy?

        @wire.send_message([:lost, "#{e.class}: #{e.message}"])
      else
        answer(payload, seconds, notes)
      end

      def running
        @running = true
        yield
      ensure
        @running = false
        Hooks.run(:unit_end)
      end

      # A test that forks without a block and forgets to exit leaves a second worker behind, which
      # must not answer in this one's name.
      def end_copy = (exit!(true) if copy?)

      def copy? = Process.pid != @pid

      # The unit has run: whatever goes wrong now loses its result, and must not run it again.
      def answer(payload, seconds, notes)
        message = @wire.encode([:done, payload, seconds, notes])
      rescue Exception => e # rubocop:disable Lint/RescueException -- a payload's own marshal_dump
        @wire.send_message([:lost, "result could not be sent to the parent process: #{e.message}"])
      else
        @wire.send_encoded(message)
      end

      def shutdown
        @driver.shutdown if @booted
      ensure
        Hooks.run(:worker_exit, @id)
      end
    end
  end
end
