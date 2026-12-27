# frozen_string_literal: true

module RSpec
  module Rails
    module Matchers
      # Counts the emails the block delivers, not those it enqueues.
      class SendEmail < BaseMatcher
        SHOWN = %i[subject from to cc bcc].freeze
        ADDRESSES = %i[from to cc bcc].freeze

        def initialize(criteria)
          super()
          @criteria = criteria
        end

        def supports_value_expectations? = false

        def supports_block_expectations? = true

        def matches?(block) = count_emails(block) == 1

        # Two are not none.
        def does_not_match?(block) = count_emails(block).zero?

        def description = 'send an email'

        def failure_message
          "#{@matching > 1 ? 'More than 1' : 'No'} matching emails were sent.\n\n#{sent_emails}"
        end

        def failure_message_when_negated = 'Expected not to send an email but it was sent.'

        private

        def count_emails(block)
          # By identity: Mail finds two messages with the same content equal.
          earlier = Set.new.compare_by_identity.merge(deliveries)
          block.call
          @sent = deliveries.reject { |email| earlier.include?(email) }
          @matching = @sent.count { |email| wanted?(email) }
        end

        def deliveries = ::ActionMailer::Base.deliveries

        def wanted?(email)
          @criteria.all? do |attribute, value|
            value = Array(value) if ADDRESSES.include?(attribute)
            values_match?(value, email.public_send(attribute))
          end
        end

        def sent_emails
          return 'There were no emails sent inside the expectation block.' if @sent.empty?

          emails = @sent.map do |email|
            "- #{SHOWN.map { |attribute| "#{attribute}: #{email.public_send(attribute)}" }.join(', ')}"
          end
          ['The following emails were sent:', *emails].join("\n")
        end
      end

      # `expect { … }.to send_email(to: 'ada@example.com', subject: /welcome/i)`: one such email.
      def send_email(criteria = {}) = SendEmail.new(criteria)
    end
  end
end
