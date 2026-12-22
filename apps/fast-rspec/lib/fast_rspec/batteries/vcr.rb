# frozen_string_literal: true

# #to_json and these constants are there for any suite that loads upstream's.
require 'json'
autoload :CGI,           'cgi/escape'
autoload :ERB,           'erb'
autoload :StringIO,      'stringio'
autoload :StringScanner, 'strscan'
autoload :Zlib,          'zlib'

require_relative '../upstream'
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
# What every request goes through loads now: TruffleRuby does not guard autoloads between
# threads, and requests come from many.
require_relative 'vcr/normalizers'
require_relative 'vcr/request'
require_relative 'vcr/response'
require_relative 'vcr/http_interaction'
require_relative 'vcr/request_handler'

# Records HTTP interactions to cassettes and replays them.
module VCR
  autoload :CucumberTags,       'fast_rspec/batteries/vcr/cucumber_tags'
  autoload :InternetConnection, 'fast_rspec/batteries/vcr/internet_connection'
  autoload :Ping,               'fast_rspec/batteries/vcr/internet_connection'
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
