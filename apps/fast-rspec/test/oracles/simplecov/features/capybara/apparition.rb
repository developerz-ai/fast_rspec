# frozen_string_literal: true

# Upstream's features/support/env.rb requires apparition, a Chrome driver that was never
# released. Cuprite drives the same browser.
require 'capybara/cuprite'
require 'capybara/rspec/matcher_proxies'

Capybara.register_driver(:apparition) do |app|
  Capybara::Cuprite::Driver.new(app, browser_options: { 'no-sandbox' => nil }, process_timeout: 60, timeout: 30)
end

# Capybara's `all` hides RSpec's in the step definitions, where Aruba needs the latter.
World(Capybara::RSpecMatcherProxies)
