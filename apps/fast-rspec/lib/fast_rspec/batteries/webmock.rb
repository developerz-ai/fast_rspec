# frozen_string_literal: true

require 'monitor'
require 'net/http'
require 'pathname'
require 'singleton'
require 'stringio'

require_relative 'webmock/version'
require_relative 'webmock/errors'
require_relative 'webmock/scope'
require_relative 'webmock/config'
require_relative 'webmock/util'
require_relative 'webmock/matchers'
require_relative 'webmock/patterns'
require_relative 'webmock/request_pattern'
require_relative 'webmock/request_signature'
require_relative 'webmock/response'
require_relative 'webmock/responses_sequence'
require_relative 'webmock/request_stub'
require_relative 'webmock/registries'
require_relative 'webmock/api'
require_relative 'webmock/control'
require_relative 'webmock/adapters'

module WebMock
  # Failure-path and per-client code: a green Net::HTTP suite never loads any of it.
  autoload :AssertionFailure,         'fast_rspec/batteries/webmock/assertion_failure'
  autoload :JsonBodyHint,             'fast_rspec/batteries/webmock/json_body_hint'
  autoload :RackResponse,             'fast_rspec/batteries/webmock/rack_response'
  autoload :RequestBodyDiff,          'fast_rspec/batteries/webmock/request_body_diff'
  autoload :RequestExecutionVerifier, 'fast_rspec/batteries/webmock/request_execution_verifier'
  autoload :RequestPatternMatcher,    'fast_rspec/batteries/webmock/rspec_matchers'
  autoload :RequestSignatureSnippet,  'fast_rspec/batteries/webmock/request_signature_snippet'
  autoload :StubRequestSnippet,       'fast_rspec/batteries/webmock/stub_request_snippet'
  autoload :VersionChecker,           'fast_rspec/batteries/webmock/version_checker'
  autoload :WebMockMatcher,           'fast_rspec/batteries/webmock/rspec_matchers'
end

require_relative 'webmock/addressable'
