# frozen_string_literal: true

module RSpec
  module Rails
    module Matchers
      module ActionMailbox
        # Asks the app's routing which mailbox a mail would end up in.
        class ReceiveInboundEmail < BaseMatcher
          def initialize(message)
            super()
            @email = MailboxExampleGroup.create_inbound_email(message)
          end

          def match(_expected, mailbox)
            router = ::ApplicationMailbox.router
            lookup = router.respond_to?(:mailbox_for) ? :mailbox_for : :match_to_mailbox
            @receiver = router.__send__(lookup, @email)
            @receiver == mailbox
          end

          def failure_message
            "expected #{mail} to route to #{actual}#{", but routed to #{@receiver} instead" if @receiver}"
          end

          def failure_message_when_negated = "expected #{mail} not to route to #{actual}"

          private

          def mail = "mail to #{@email.mail.to.to_sentence}"
        end
      end

      # expect(SupportMailbox).to receive_inbound_email(to: 'help@example.com')
      def receive_inbound_email(message) = ActionMailbox::ReceiveInboundEmail.new(message)
    end
  end
end
