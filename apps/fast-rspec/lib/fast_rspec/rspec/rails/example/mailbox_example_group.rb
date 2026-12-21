# frozen_string_literal: true

module RSpec
  module Rails
    # `type: :mailbox`: `process(from: …, body: …)` hands an inbound email to the described mailbox.
    module MailboxExampleGroup
      extend ActiveSupport::Concern

      if FeatureCheck.has_action_mailbox?
        require 'action_mailbox/test_helper'
        extend ::ActionMailbox::TestHelper

        # Takes the parts of a mail as a hash, or its source.
        def self.create_inbound_email(message)
          return create_inbound_email_from_mail(**message) if message.is_a?(Hash)

          create_inbound_email_from_source(message.to_s)
        end
      else
        def self.create_inbound_email(_message) = raise('Could not load ActionMailbox::TestHelper')
      end

      module ClassMethods
        def mailbox_class = described_class
      end

      included { subject { described_class } }

      def process(message)
        MailboxExampleGroup.create_inbound_email(message).tap { |email| self.class.mailbox_class.receive(email) }
      end

      def have_been_delivered = satisfy('have been delivered', &:delivered?)

      def have_bounced = satisfy('have bounced', &:bounced?)

      def have_failed = satisfy('have failed', &:failed?)
    end
  end
end
