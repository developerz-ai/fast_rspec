# frozen_string_literal: true

require_relative 'vcr/version'
require_relative 'vcr/errors'
require_relative 'vcr/logger'
require_relative 'vcr/hooks'
require_relative 'vcr/library_hooks'
require_relative 'vcr/request_ignorer'
require_relative 'vcr/request_matcher_registry'
require_relative 'vcr/serializers'
require_relative 'vcr/persisters'
require_relative 'vcr/cassette'
require_relative 'vcr/linked_cassette'
require_relative 'vcr/configuration'

# Records HTTP interactions to cassettes and replays them.
module VCR
  autoload :CucumberTags,       'fast_rspec/batteries/vcr/cucumber_tags'
  autoload :HTTPInteraction,    'fast_rspec/batteries/vcr/http_interaction'
  autoload :InternetConnection, 'fast_rspec/batteries/vcr/internet_connection'
  autoload :Normalizers,        'fast_rspec/batteries/vcr/normalizers'
  autoload :Ping,               'fast_rspec/batteries/vcr/internet_connection'
  autoload :Request,            'fast_rspec/batteries/vcr/request'
  autoload :RequestHandler,     'fast_rspec/batteries/vcr/request_handler'
  autoload :Response,           'fast_rspec/batteries/vcr/response'
  autoload :ResponseStatus,     'fast_rspec/batteries/vcr/response'
  autoload :VersionChecker,     'fast_rspec/batteries/vcr/version_checker'

  module RSpec
    autoload :Metadata, 'fast_rspec/batteries/vcr/rspec_metadata'
  end

  module Middleware
    autoload :CassetteArguments, 'fast_rspec/batteries/vcr/middleware/rack'
    autoload :Faraday,           'fast_rspec/batteries/vcr/middleware/faraday'
    autoload :Rack,              'fast_rspec/batteries/vcr/middleware/rack'
  end
end

require_relative 'vcr/contexts'
require_relative 'vcr/control'
require_relative 'vcr/deprecations'
