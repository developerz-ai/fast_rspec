# frozen_string_literal: true

require 'fast_rspec/batteries/vcr/middleware/excon'

module VCR
  class LibraryHooks
    module Excon
      def self.configure_middleware
        middlewares = ::Excon.defaults[:middlewares]
        middlewares << Middleware::Excon::Request
        middlewares.insert(middlewares.index(::Excon::Middleware::ResponseParser) + 1, Middleware::Excon::Response)
      end

      configure_middleware
    end
  end
end

VCR.configuration.after_library_hooks_loaded do
  if defined?(WebMock::HttpLibAdapters::ExconAdapter)
    WebMock::HttpLibAdapters::ExconAdapter.disable!
    # "webmock/rspec" enables every adapter again before the suite.
    if defined?(RSpec.configure)
      RSpec.configure { |config| config.before(:suite) { WebMock::HttpLibAdapters::ExconAdapter.disable! } }
    end
  end
end
