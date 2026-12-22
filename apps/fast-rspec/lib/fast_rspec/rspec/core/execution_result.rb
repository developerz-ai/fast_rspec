# frozen_string_literal: true

module RSpec
  module Core
    class Example
      # What happened when an example ran.
      class ExecutionResult
        include HashImitatable

        # `status` is nil until the example has finished, then :passed, :failed or :pending.
        attr_accessor :status, :exception, :started_at, :finished_at, :run_time
        # `pending_exception` is the failure that justified the pending mark.
        attr_accessor :pending_message, :pending_exception, :pending_fixed

        def pending_fixed? = pending_fixed ? true : false

        # Pending, but its body was never run.
        def example_skipped? = status == :pending && !pending_exception

        def record_finished(status, finished_at)
          @status = status
          finish_at(finished_at)
        end

        # For examples interrupted before they could finish normally.
        def ensure_timing_set(clock)
          finish_at(clock.now) unless finished_at
        end

        private

        def finish_at(time)
          @finished_at = time
          @run_time = (time - started_at).to_f
        end

        # Statuses were strings in the hash this used to be.
        def hash_for_delegation
          hash = super
          hash[:status] &&= status.to_s
          hash
        end

        def set_value(name, value)
          super(name, name == :status ? value&.to_sym : value)
        end

        def get_value(name)
          name == :status ? status&.to_s : super
        end

        def issue_deprecation(_method_name, *_args)
          RSpec.deprecate('Treating `metadata[:execution_result]` as a hash',
                          replacement: 'the attributes methods to access the data')
        end
      end
    end
  end
end
