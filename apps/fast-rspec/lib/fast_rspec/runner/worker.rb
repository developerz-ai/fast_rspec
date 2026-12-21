# frozen_string_literal: true

module FastRspec
  module Runner
    # Child side: pull an index, run that unit, answer with one message.
    class Worker
      def initialize(id, driver, wire)
        @id = id
        @driver = driver
        @wire = wire
      end

      def run
        return unless boot

        while (index = @wire.read_index) && index != Wire::STOP
          serve(index)
        end
        @wire.send_message([:bye, shutdown])
      rescue Wire::Closed
        nil # the parent is gone; nobody is left to tell
      end

      # parallel_tests convention: the first worker is '', then '2', '3', …
      def self.env_number(id) = id.zero? ? '' : (id + 1).to_s

      private

      def boot
        Runner.enter_worker(@id)
        ENV['TEST_ENV_NUMBER'] = self.class.env_number(@id)
        Hooks.run(:worker_boot, @id)
        @driver.boot(@id)
        @wire.send_message([:ready])
        true
      rescue Exception => e # rubocop:disable Lint/RescueException -- reported by the parent
        @wire.send_message([:fatal, "#{e.class}: #{e.message}\n#{Array(e.backtrace).join("\n")}"])
        false
      end

      def serve(index)
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        payload = @driver.call(@driver.units[index])
      rescue Exception => e # rubocop:disable Lint/RescueException -- reported by the parent
        @wire.send_message([:lost, "#{e.class}: #{e.message}"])
      else
        answer(payload, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started)
      end

      # The unit has run: whatever goes wrong now loses its result, and must not run it again.
      def answer(payload, seconds)
        message = @wire.encode([:done, payload, seconds])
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
