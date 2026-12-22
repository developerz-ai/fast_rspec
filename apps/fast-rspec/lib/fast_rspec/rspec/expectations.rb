# frozen_string_literal: true

require 'fast_rspec/rspec/support'
require 'fast_rspec/rspec/support/warnings'
require 'fast_rspec/rspec/support/object_formatter'
require 'fast_rspec/rspec/matchers'

module RSpec
  Support.define_optimized_require_for_rspec(:expectations) { |path| require "rspec/#{path}" }

  # `expect(...)`, `should`, and what happens when they are not met.
  module Expectations
    autoload :BlockSnippetExtractor, 'fast_rspec/rspec/expectations/block_snippet_extractor'
    autoload :FailureAggregator,     'fast_rspec/rspec/expectations/failure_aggregator'
    autoload :LegacyMatcherAdapter,  'fast_rspec/rspec/expectations/legacy_matcher_adapter'
    autoload :LegacyMacherAdapter,   'fast_rspec/rspec/expectations/legacy_matcher_adapter'

    # Descends from Exception so that a bare `rescue` in the code under test cannot swallow it.
    class ExpectationNotMetError < Exception # rubocop:disable Lint/InheritException
    end

    # Several failures from one `aggregate_failures` block.
    class MultipleExpectationsNotMetError < ExpectationNotMetError
    end
  end
end

require 'fast_rspec/rspec/expectations/expectation_target'
require 'fast_rspec/rspec/expectations/configuration'
require 'fast_rspec/rspec/expectations/fail_with'
require 'fast_rspec/rspec/expectations/handler'
require 'fast_rspec/rspec/expectations/version'
