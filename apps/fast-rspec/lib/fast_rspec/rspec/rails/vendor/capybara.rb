# frozen_string_literal: true

module RSpec
  module Rails
    # Capybara's DSL and matchers for the spec types that render pages. Not deferred like the
    # types themselves: its hooks have to precede the suite's own, and suites count on
    # rspec/rails having loaded it.
    module CapybaraSupport
      BROWSER_TYPES = %i[feature system].freeze
      PAGE_TYPES = %i[view helper mailer controller].freeze

      class << self
        # The driver of system specs that choose none, and `driven_by` options for it.
        attr_accessor :system_driver
      end

      def self.install(config)
        return unless defined?(::Capybara) || FastRspec::Detect.gem?('capybara')

        require 'capybara/rspec'
        require 'capybara/rails'
        BROWSER_TYPES.each { |type| config.include ::Capybara::DSL, type: type }
        (BROWSER_TYPES + PAGE_TYPES).each { |type| config.include ::Capybara::RSpecMatchers, type: type }
      end
    end
  end
end

RSpec::Rails::CapybaraSupport.install(RSpec.configuration)
