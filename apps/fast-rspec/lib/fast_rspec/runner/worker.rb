# frozen_string_literal: true

module FastRspec
  module Runner
    # Child side: pull an index, run that unit, answer with one message.
    class Worker
      # The exit status that says, in place of the wire, that a test has closed the wire.
      DISCONNECTED = 113

      def initialize(id, driver, wire)
        @id = id
        @driver = driver
        @wire = wire
        @pid = Process.pid
        @stopwatch = Stopwatch.new
      end

      def run
        return unless boot

        while (index = @wire.read_index) && index != Wire::STOP
          serve(index)
        end
        @wire.send_message([:bye, shutdown])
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

      def boot
        # The parent passes on what it gets. Between units there is nothing to stop: it will hand
        # out no more of them.
        trap('INT') { @driver.stop_early if @running }
        Runner.enter_worker(@id)
        ENV['TEST_ENV_NUMBER'] = self.class.env_number(@id)
        # A suite that a test runs in a process of its own must not start as many workers again.
        ENV['FAST_RSPEC_WORKERS'] = '1'
        Hooks.run(:worker_boot, @id)
        @driver.boot(@id)
        @wire.send_message([:ready])
        true
      rescue Exception => e # rubocop:disable Lint/RescueException -- reported by the parent
        # Ours say what to do about them; where they were raised would only bury that.
        reason = e.is_a?(FastRspec::Error) ? e.message : "#{e.class}: #{e.message}\n#{Array(e.backtrace).join("\n")}"
        @wire.send_message([:fatal, reason])
        false
      end

      def serve(index)
        notes = Notes.new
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
        @driver.shutdown
      ensure
        Hooks.run(:worker_exit, @id)
      end
    end
  end
end
