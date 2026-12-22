# frozen_string_literal: true

module FactoryBotRails
  # Lets factories call `file_fixture`, answered by the running test. Tests on different
  # threads each see their own, and so do the threads a test starts, which inherit fiber
  # storage; a thread started before any test falls back to the latest one.
  module FileFixtureSupport
    STORAGE_KEY = :factory_bot_file_fixture_support
    private_constant :STORAGE_KEY

    # Class-level accessors, as `FactoryBot::SyntaxRunner.file_fixture_support`.
    module Accessors
      def file_fixture_support = Fiber[STORAGE_KEY] || @file_fixture_support

      def file_fixture_support=(test)
        Fiber[STORAGE_KEY] = test
        @file_fixture_support = test
      end
    end

    class << self
      def included(base)
        super
        base.extend(Accessors)
      end

      def install
        ::FactoryBot::SyntaxRunner.include(self)
        ::ActiveSupport.on_load(:active_support_test_case) do
          setup { ::FactoryBot::SyntaxRunner.file_fixture_support = self }
        end
        return unless defined?(::RSpec) && ::RSpec.respond_to?(:configure)

        ::RSpec.configure do |config|
          config.before { ::FactoryBot::SyntaxRunner.file_fixture_support = self }
        end
      end
    end

    def file_fixture(...) = self.class.file_fixture_support.file_fixture(...)
  end
end
