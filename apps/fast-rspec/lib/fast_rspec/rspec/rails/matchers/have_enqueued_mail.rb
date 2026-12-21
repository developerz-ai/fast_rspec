# frozen_string_literal: true

require 'rspec/mocks/argument_matchers'
require_relative 'active_job'

module RSpec
  module Rails
    module Matchers
      # `deliver_later` enqueues a job whose arguments are the mailer, its method, `deliver_now`
      # and the mail's own arguments, wrapped differently by each kind of delivery job.
      class HaveEnqueuedMail < ActiveJob::HaveEnqueuedJob
        # What a delivery job's arguments say, in one shape for every kind of job.
        Delivery = Struct.new(:mailer, :method_name, :delivery_method, :params, :args) do
          def self.from(arguments, parameterized:)
            mailer, method_name, delivery_method, *args = arguments
            params = args.shift if parameterized
            wrapper = args.last
            if wrapper.is_a?(Hash) && (wrapper.key?(:args) || wrapper.key?(:params))
              params = wrapper[:params]
              args = wrapper.fetch(:args, [])
            end
            new(mailer, method_name, delivery_method, params, args)
          end

          def name = "#{mailer}.#{method_name}"
        end

        def initialize(mailer_class, method_name)
          super(nil)
          @mailer_class = mailer_class
          @method_name = method_name
        end

        def description = "enqueues #{mail_name}"

        def matches?(block)
          unless block.respond_to?(:call)
            raise ArgumentError, 'have_enqueued_mail and enqueue_mail only work with block arguments'
          end
          unless adapter.is_a?(::ActiveJob::QueueAdapters::TestAdapter)
            raise StandardError, 'To use HaveEnqueuedMail matcher set `ActiveJob::Base.queue_adapter = :test`'
          end

          super
        end

        def failure_message
          return @signature_error if @signature_error

          others = @others.select { |job| delivery_job?(job) }.map { |job| "\n  #{describe_job(job)}" }
          "expected to enqueue #{expectation}#{"\nQueued deliveries:#{others.join}" if others.any?}"
        end

        def failure_message_when_negated = "expected not to enqueue #{expectation}"

        private

        def job_matches?(job)
          return false unless delivery_job?(job)

          delivery = delivery(job)
          (@mailer_class.nil? || delivery.mailer == @mailer_class.name) &&
            (@method_name.nil? || delivery.method_name == @method_name.to_s)
        end

        def delivery_job?(job)
          parameterized?(job) ||
            (FeatureCheck.has_action_mailer_unified_delivery? && job[:job] <= ::ActionMailer::MailDeliveryJob) ||
            (FeatureCheck.has_action_mailer_legacy_delivery_job? && job[:job] <= ::ActionMailer::DeliveryJob)
        end

        def parameterized?(job)
          FeatureCheck.has_action_mailer_parameterized? && job[:job] <= ::ActionMailer::Parameterized::DeliveryJob
        end

        def delivery(job) = Delivery.from(arguments_of(job), parameterized: parameterized?(job))

        # What `with` compares and its block gets. Arguments only when the mail has no params;
        # otherwise params and arguments, the way the job carries them.
        def deserialize_arguments(job)
          delivery = delivery(job)
          return delivery.args if delivery.params.nil?
          return [delivery.params, *delivery.args] if parameterized?(job)

          [{ params: delivery.params, args: delivery.args }]
        end

        # ActiveJob turns a job's keywords back into a hash, except where an argument no longer
        # deserializes: then all it has is the serialized form, with the keywords marked.
        def arguments_of(job)
          *args, last = job_arguments(job)
          return [*args, last] unless last.is_a?(Hash) && last.key?('_aj_ruby2_keywords')

          [*args, last.slice(*last['_aj_ruby2_keywords']).transform_keys(&:to_sym)]
        end

        def signature_error(jobs)
          return if @method_name.nil? || !verify_signatures?

          jobs.each do |job|
            error = argument_error(delivery(job).mailer.constantize, @method_name, delivery(job).args)
            return error if error
          end
          nil
        end

        def mail_name = [@mailer_class ? @mailer_class.name : 'ActionMailer::Base', @method_name].compact.join('.')

        def expectation
          times = @expected_number == 1 ? 'time' : 'times'
          parts = ["#{mail_name} #{message_expectation_modifier} #{@expected_number} #{times}"]
          parts << "with #{@args}," if @args.any?
          parts << "on queue #{@queue}," if @queue
          parts << "at #{@at.inspect}," if @at
          parts << "but enqueued #{@found_count}"
          parts.join(' ')
        end

        def describe_job(job)
          args = deserialize_arguments(job)
          parts = []
          parts << "with #{args}" if args.any?
          parts << "on queue #{job[:queue]}" if job[:queue] && job[:queue] != 'mailers'
          parts << "at #{Time.at(job[:at])}" if job[:at]
          "#{delivery(job).name} #{parts.join(', ')}".strip
        end
      end

      # expect { … }.to have_enqueued_mail(UserMailer, :welcome).with(user)
      def have_enqueued_mail(mailer_class = nil, mail_method_name = nil)
        HaveEnqueuedMail.new(mailer_class, mail_method_name)
      end
      alias have_enqueued_email have_enqueued_mail
      alias enqueue_mail have_enqueued_mail
      alias enqueue_email have_enqueued_mail
    end
  end
end
