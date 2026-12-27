# frozen_string_literal: true

module RSpec
  module Rails
    # rspec-rails loads every kind of group from the start, and with them Rails' test cases. Here a kind loads with
    # its first group. But specs of any kind may mention what those files define on the side, such as
    # Action Cable's connection test helpers, for which Rails itself has no autoload.
    #
    # Each name has the very file that defines it: Ruby also loads the file of an autoload where the constant is
    # opened, and any other file would then load in the middle of Rails' own.
    module LateNames
      FILES = {
        'AbstractController' => { 'abstract_controller/error' => %i[Error] },
        'ActionCable::Channel' => {
          'action_cable/channel/test_case' => %i[NonInferrableChannelError]
        },
        'ActionCable::Connection' => {
          'action_cable/connection/test_case' => %i[Assertions NonInferrableConnectionError TestCookieJar TestCookies]
        },
        'ActionController' => {
          'action_controller/log_subscriber' => %i[LogSubscriber],
          'action_controller/metal' => %i[MiddlewareStack],
          'action_controller/metal/renderers' => %i[MissingRenderer],
          'action_controller/metal/request_forgery_protection' => %i[InvalidCrossOriginRequest],
          'action_controller/test_case' => %i[LiveTestResponse TestSession]
        },
        'ActionDispatch' => {
          'action_dispatch/testing/request_encoder' => %i[RequestEncoder],
          'action_dispatch/testing/test_helpers/page_dump_helper' => %i[TestHelpers]
        },
        'ActionMailbox' => { 'action_mailbox/test_helper' => %i[TestHelper] },
        'ActionMailer' => { 'action_mailer/test_case' => %i[NonInferrableMailerError] },
        'ActiveSupport::CurrentAttributes' => { 'active_support/current_attributes/test_helper' => %i[TestHelper] },
        'ActiveSupport::ExecutionContext' => { 'active_support/execution_context/test_helper' => %i[TestHelper] },
        'ActiveSupport::Testing' => %i[
          Assertions ConstantLookup ConstantStubbing Declarative Deprecation ErrorReporterAssertions Isolation
          SetupAndTeardown TaggedLogging TestsWithoutAssertions
        ].to_h { |name| ["active_support/testing/#{name.to_s.underscore}", [name]] },
        'Rails' => { 'rails/dom/testing/assertions' => %i[Dom] }
      }.freeze
      # Since Rails 8.1. Apart, as `defined?` holds for an autoload even if there is no such file.
      NEWER_FILES = {
        'ActionController' => { 'action_controller/structured_event_subscriber' => %i[StructuredEventSubscriber] },
        'ActiveSupport::Testing' => {
          'active_support/testing/event_reporter_assertions' => %i[EventReporterAssertions],
          'active_support/testing/notification_assertions' => %i[NotificationAssertions]
        }
      }.freeze
      BEFORE_RAILS_82_FILES = {
        'ActionCable::Channel' => { 'action_cable/channel/test_case' => %i[ChannelStub ConnectionStub] },
        'ActionCable::Connection' => { 'action_cable/connection/test_case' => %i[TestConnection TestRequest] },
        'ActionController' => { 'action_controller/metal/request_forgery_protection' => %i[InvalidAuthenticityToken] }
      }.freeze
      # Rails 8.2 uses a real connection and resolves InvalidAuthenticityToken through a deprecation accessor.
      RAILS_82_FILES = {
        'ActionCable::Channel' => { 'action_cable/channel/test_case' => %i[ChannelExt] },
        'ActionCable::Connection' => { 'action_cable/connection/test_case' => %i[TestServer TestSocket TestTimer] }
      }.freeze
      private_constant :FILES, :NEWER_FILES, :BEFORE_RAILS_82_FILES, :RAILS_82_FILES

      class << self
        # The names of the frameworks the app has loaded.
        def install!
          version = ::Rails.gem_version.release
          register(FILES)
          register(NEWER_FILES) if version >= Gem::Version.new('8.1')
          register(version >= Gem::Version.new('8.2') ? RAILS_82_FILES : BEFORE_RAILS_82_FILES)
        end

        private

        def register(owners)
          owners.each do |owner, files|
            next unless Object.const_defined?(owner[/\A\w+/])

            files.each { |file, names| names.each { |name| Object.const_get(owner).autoload(name, file) } }
          end
        end
      end
    end
  end
end
