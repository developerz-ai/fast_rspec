# frozen_string_literal: true

module RSpec
  module Rails
    # Which Rails frameworks the app has loaded. Generators and third-party gems ask too.
    module FeatureCheck
      module_function

      def has_active_job? = defined?(::ActiveJob)

      def has_active_record? = defined?(::ActiveRecord)

      def has_active_record_migration? = has_active_record? && defined?(::ActiveRecord::Migration)

      def has_action_mailer? = defined?(::ActionMailer)

      def has_action_mailer_preview? = has_action_mailer? && defined?(::ActionMailer::Preview)

      def has_action_mailer_parameterized?
        has_action_mailer? && defined?(::ActionMailer::Parameterized::DeliveryJob)
      end

      def has_action_mailer_unified_delivery? = has_action_mailer? && defined?(::ActionMailer::MailDeliveryJob)

      def has_action_mailer_legacy_delivery_job? = defined?(::ActionMailer::DeliveryJob)

      def has_action_cable_testing? = defined?(::ActionCable)

      def has_action_mailbox? = defined?(::ActionMailbox)

      def type_metatag(type) = "type: :#{type}"
    end
  end
end
