# frozen_string_literal: true

require 'fast_rspec/rspec/mocks'

extend RSpec::Mocks::ExampleMethods # rubocop:disable Style/MixinUsage -- for use on `main`

RSpec::Mocks.setup
