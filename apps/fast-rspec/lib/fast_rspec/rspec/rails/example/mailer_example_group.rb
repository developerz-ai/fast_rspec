# frozen_string_literal: true

module RSpec
  module Rails
    # `type: :mailer`: Rails' mailer test case, plus the app's URL helpers.
    module MailerExampleGroup
      if FeatureCheck.has_action_mailer?
        extend ActiveSupport::Concern
        include RailsExampleGroup
        include ::ActionMailer::TestCase::Behavior

        included do
          include ::Rails.application.routes.url_helpers

          options = ::Rails.configuration.action_mailer.default_url_options
          self.default_url_options = default_url_options.merge(options) if options.present?
        end

        module ClassMethods
          def mailer_class = described_class
        end
      end
    end
  end
end
