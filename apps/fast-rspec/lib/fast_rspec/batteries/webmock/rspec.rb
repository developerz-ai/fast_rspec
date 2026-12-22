# frozen_string_literal: true

require_relative '../webmock'
require 'rspec/core'
require 'rspec/expectations'
require_relative 'rspec_matchers'

# Before the application loads: a subclass of Net::HTTP it defines has to be one of ours.
WebMock.enable!

RSpec.configure do |config|
  config.include WebMock::API
  config.include WebMock::Matchers

  config.before(:suite) { WebMock.enable! }
  config.after(:suite) { WebMock.disable! }

  # Around rather than after, so stubs outlive every `after` hook of the example.
  config.around(:each) do |example|
    example.run
    WebMock.reset!
  end
end

WebMock::AssertionFailure.error_class = RSpec::Expectations::ExpectationNotMetError
