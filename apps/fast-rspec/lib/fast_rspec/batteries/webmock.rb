# frozen_string_literal: true

# Time.parse, #to_json and these constants are there for any suite that loads upstream's.
require 'json'
require 'time'
autoload :Digest,        'digest'
autoload :PP,            'pp'
autoload :Psych,         'psych'
autoload :Resolv,        'resolv'
autoload :SecureRandom,  'securerandom'
autoload :StringScanner, 'strscan'
autoload :YAML,          'yaml'

require 'monitor'
require 'net/http'
require 'pathname'
require 'singleton'
require 'stringio'

require_relative '../upstream'
require_relative '../stdlib/late_methods'
FastRspec::LateMethods.add(Kernel, 'pp', :pretty_inspect)
FastRspec::LateMethods.add(Object, 'yaml', :to_yaml)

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
  autoload :CommonSubsequence,        'fast_rspec/batteries/webmock/common_subsequence'
  autoload :JsonBodyHint,             'fast_rspec/batteries/webmock/json_body_hint'
  autoload :JsonComparison,           'fast_rspec/batteries/webmock/json_comparison'
  autoload :JsonDiffText,             'fast_rspec/batteries/webmock/json_diff_text'
  autoload :PatternParts,             'fast_rspec/batteries/webmock/pattern_parts'
  autoload :RackResponse,             'fast_rspec/batteries/webmock/rack_response'
  autoload :RequestBodyDiff,          'fast_rspec/batteries/webmock/request_body_diff'
  autoload :RequestExecutionVerifier, 'fast_rspec/batteries/webmock/request_execution_verifier'
  autoload :RequestPatternMatcher,    'fast_rspec/batteries/webmock/rspec_matchers'
  autoload :RequestSignatureSnippet,  'fast_rspec/batteries/webmock/request_signature_snippet'
  autoload :StubRequestSnippet,       'fast_rspec/batteries/webmock/stub_request_snippet'
  autoload :TextBodyDiff,             'fast_rspec/batteries/webmock/text_body_diff'
  autoload :TrailingSlashHint,        'fast_rspec/batteries/webmock/trailing_slash_hint'
  autoload :VersionChecker,           'fast_rspec/batteries/webmock/version_checker'
  autoload :WebMockMatcher,           'fast_rspec/batteries/webmock/rspec_matchers'
end

require_relative 'webmock/addressable'
