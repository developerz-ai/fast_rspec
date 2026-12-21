# frozen_string_literal: true

require_relative '../webmock'
require_relative 'rspec_matchers'

WebMock.enable!

World(WebMock::API, WebMock::Matchers)

After { WebMock.reset! }
