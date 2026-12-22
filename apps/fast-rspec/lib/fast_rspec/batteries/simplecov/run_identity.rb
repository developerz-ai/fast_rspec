# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # Tells this run's entries in .resultset.json from an earlier run's.
  module RunIdentity
    class << self
      # The same for every worker of a run.
      def current
        prepare
        @current
      end

      # False when the id is a guess another run may repeat.
      def authoritative?
        prepare
        @authoritative
      end

      # Before anything forks: children share it.
      def prepare
        @current, @authoritative = generate unless defined?(@current)
        worker_id
      end

      def worker_id
        @worker_id ||= set('SIMPLECOV_WORKER_ID') || worker_number || Process.pid.to_s
      end

      private

      def generate
        id = set('SIMPLECOV_RUN_ID')
        return [id, true] if id

        pid_file = set('PARALLEL_PID_FILE')
        return ["parallel-tests:#{File.expand_path(pid_file)}", true] if pid_file
        return ["parallel-parent:#{Process.ppid}", false] if ParallelAdapters.current

        require 'securerandom'
        [SecureRandom.uuid, true]
      end

      def worker_number
        number = ENV.fetch('TEST_ENV_NUMBER', nil)
        number == '' ? '1' : number
      end

      def set(name)
        value = ENV.fetch(name, '')
        value unless value.empty?
      end
    end
  end
end
