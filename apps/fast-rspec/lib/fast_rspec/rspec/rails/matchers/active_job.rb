# frozen_string_literal: true

require 'active_job/base'
require 'active_job/arguments'

module RSpec
  module Rails
    module Matchers
      # Matchers over the jobs ActiveJob's test adapter recorded.
      module ActiveJob
        class Base < BaseMatcher
          include Counting

          def initialize(job = nil)
            super()
            @job = job
            @args = []
            exactly(1)
          end

          # The block gets the arguments of each job that matches, for expectations on them.
          def with(*args, &block)
            @args = args
            @block = block if block
            self
          end

          def on_queue(queue)
            @queue = queue.to_s
            self
          end

          def at_priority(priority)
            @priority = priority.to_i
            self
          end

          # A time, a matcher for one, or :no_wait.
          def at(time)
            # A job's time went through a float, which rounds.
            @at = time.is_a?(Time) ? Time.at(time.to_f) : time
            self
          end

          def failure_message
            return @signature_error if @signature_error

            others = @others.map { |job| "\n  #{describe_job(job)}" }
            "expected to #{self.class::ACTION} #{expectation}#{"\nQueued jobs:#{others.join}" if others.any?}"
          end

          def failure_message_when_negated = "expected not to #{self.class::ACTION} #{expectation}"

          def supports_block_expectations? = true

          private

          def check(jobs)
            found, @others = jobs.partition { |job| matching_job?(job) }
            @found_count = found.size
            @signature_error = signature_error(found)
            @signature_error.nil? && expected_count?(@found_count)
          end

          def matching_job?(job)
            wanted = job_matches?(job) && queue_matches?(job) && arguments_match?(job) &&
                     time_matches?(job) && priority_matches?(job)
            @block&.call(*deserialize_arguments(job)) if wanted
            wanted
          end

          def job_matches?(job) = @job.nil? || @job == job[:job]

          def queue_matches?(job) = @queue.nil? || @queue == job[:queue]

          def priority_matches?(job) = @priority.nil? || @priority == job[:priority]

          # As upstream: `with(nil)` and `with(false)` ask for nothing.
          def arguments_match?(job) = @args.none? || arguments_match_list?(@args, job)

          def arguments_match_list?(expected, job)
            matcher = RSpec::Mocks::ArgumentListMatcher.new(*round_trip(expected))
            matcher.args_match?(*deserialize_arguments(job))
          end

          def time_matches?(job)
            return true unless @at
            return job[:at].nil? if @at == :no_wait
            return false unless job[:at]

            scheduled = Time.at(job[:at])
            return true if values_match?(@at, scheduled)

            warn_about_precision if @at.is_a?(Time) && values_match?(@at.change(usec: 0), scheduled)
            false
          end

          def warn_about_precision
            RSpec.warn_with(<<~WARNING.chomp)
              [WARNING] The time given to `at(...)` differs from the job's only by its microseconds,
              a precision error: `Time.current` has them, but the times Rails computes for `wait: 5`
              or `5.seconds.from_now` do not always. If they do not matter, drop them:

              `Time.current.change(usec: 0)`

              RSpec cannot tell whether they were meant, so the expectation fails.
            WARNING
          end

          # A job that would raise ArgumentError when performed must not pass as enqueued.
          def signature_error(jobs)
            return unless verify_signatures?

            jobs.each do |job|
              error = argument_error(job[:job], :perform, deserialize_arguments(job))
              return error if error
            end
            nil
          end

          # The same setting that has partial doubles check their arguments.
          def verify_signatures?
            return false unless defined?(RSpec::Mocks) && RSpec::Mocks.respond_to?(:configuration)

            config = RSpec::Mocks.configuration
            config.verify_partial_doubles? && !config.temporarily_suppress_partial_double_verification
          end

          def argument_error(receiver, method_name, args)
            signature = RSpec::Support::MethodSignature.new(receiver.public_instance_method(method_name))
            verifier = RSpec::Support::StrictSignatureVerifier.new(signature, args)
            return if verifier.valid?

            "Incorrect arguments passed to #{receiver.name}: #{verifier.error_message}"
          end

          # Expected arguments take the way of the actual ones, which may change them (times lose
          # precision, for instance). Matchers cannot and stay as they are.
          def round_trip(args)
            ::ActiveJob::Arguments.deserialize(::ActiveJob::Arguments.serialize(args))
          rescue ::ActiveJob::SerializationError
            args
          end

          # Overridden where a job wraps the arguments of something else.
          def deserialize_arguments(job) = job_arguments(job)

          def job_arguments(job)
            ::ActiveJob::Arguments.deserialize(job[:args])
          rescue ::ActiveJob::DeserializationError
            job[:args]
          end

          def expectation
            parts = ["#{message_expectation_modifier} #{@expected_number} jobs"]
            parts << "with #{@args}" if @args.any?
            parts << "on queue #{@queue}" if @queue
            parts << "at #{@at.inspect}" if @at
            parts << "with priority #{@priority}" if @priority
            parts << "but #{self.class::ACTION}#{'e' unless self.class::ACTION.end_with?('e')}d #{@found_count}"
            parts.join(', ')
          end

          def describe_job(job)
            parts = []
            parts << "with #{deserialize_arguments(job)}" if job[:args].any?
            parts << "on queue #{job[:queue]}" if job[:queue]
            parts << "at #{Time.at(job[:at])}" if job[:at]
            parts << (job[:priority] ? "with priority #{job[:priority]}" : 'with no priority specified')
            "#{job[:job].name} job #{parts.join(', ')}"
          end

          def adapter = ::ActiveJob::Base.queue_adapter
        end

        # `not_to` means none at all, whatever count the message mentions.
        module NoneWhenNegated
          def does_not_match?(actual)
            at_least(1)
            !matches?(actual)
          end
        end

        class HaveEnqueuedJob < Base
          include NoneWhenNegated

          ACTION = 'enqueue'

          def matches?(block)
            unless block.is_a?(Proc)
              raise ArgumentError, 'have_enqueued_job and enqueue_job only support block expectations'
            end

            # Not by count: performing jobs in the block takes them off the list.
            earlier = Set.new.compare_by_identity.merge(adapter.enqueued_jobs)
            block.call
            check(adapter.enqueued_jobs.reject { |job| earlier.include?(job) })
          end
        end

        class HaveBeenEnqueued < Base
          include NoneWhenNegated

          ACTION = 'enqueue'

          def matches?(job)
            @job = job
            check(adapter.enqueued_jobs)
          end

          def supports_block_expectations? = false
        end

        class HavePerformedJob < Base
          ACTION = 'perform'

          def matches?(block)
            raise ArgumentError, 'have_performed_job only supports block expectations' unless block.is_a?(Proc)

            earlier = adapter.performed_jobs.size
            block.call
            check(adapter.performed_jobs.drop(earlier))
          end
        end

        class HaveBeenPerformed < Base
          ACTION = 'perform'

          def matches?(job)
            @job = job
            check(adapter.performed_jobs)
          end

          def supports_block_expectations? = false
        end
      end

      # expect { … }.to have_enqueued_job(MyJob).with(42).on_queue(:low).at(noon)
      def have_enqueued_job(job = nil)
        check_active_job_adapter
        ActiveJob::HaveEnqueuedJob.new(job)
      end
      alias enqueue_job have_enqueued_job

      # expect(MyJob).to have_been_enqueued
      def have_been_enqueued
        check_active_job_adapter
        ActiveJob::HaveBeenEnqueued.new
      end

      # expect { … }.to have_performed_job(MyJob)
      def have_performed_job(job = nil)
        check_active_job_adapter
        ActiveJob::HavePerformedJob.new(job)
      end
      alias perform_job have_performed_job

      # expect(MyJob).to have_been_performed
      def have_been_performed
        check_active_job_adapter
        ActiveJob::HaveBeenPerformed.new
      end

      private

      def check_active_job_adapter
        return if ::ActiveJob::Base.queue_adapter.is_a?(::ActiveJob::QueueAdapters::TestAdapter)

        raise StandardError, 'To use ActiveJob matchers set `ActiveJob::Base.queue_adapter = :test`'
      end
    end
  end
end
