# frozen_string_literal: true

require_relative 'boot'
require 'rails/all'

Bundler.require(*Rails.groups)

module Sample
  class Application < Rails::Application
    config.load_defaults Rails::VERSION::STRING.to_f
    config.eager_load = false
    config.secret_key_base = 'not a secret: this app only exists in tests'
    config.logger = Logger.new(nil)
    config.active_support.deprecation = :silence
    config.active_support.to_time_preserves_timezone = :zone if Rails::VERSION::STRING.start_with?('8.0')
    config.action_controller.allow_forgery_protection = false
    config.action_dispatch.show_exceptions = :none
    config.action_mailer.delivery_method = :test
    config.action_mailer.default_url_options = { host: 'example.org' }
    config.active_job.queue_adapter = :test
    config.active_storage.service = :test
  end
end
