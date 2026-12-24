# frozen_string_literal: true

unless defined?(Bundler)
  require_relative '../../../fast_rspec/upstream/unasked'
  return if FastRspec::Upstream.goes_first?(__FILE__)
end

# Upstream require path → FastRspec's own implementation. See docs/idea/06-batteries.md.
require 'fast_rspec/batteries/webmock'
require 'fast_rspec/batteries/webmock/rspec_matchers'
