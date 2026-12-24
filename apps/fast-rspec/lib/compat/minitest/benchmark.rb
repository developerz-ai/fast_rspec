# frozen_string_literal: true

unless defined?(Bundler)
  require_relative '../../fast_rspec/upstream/unasked'
  return if FastRspec::Upstream.goes_first?(__FILE__)
end

# Upstream require path → FastRspec's own implementation. See docs/idea/02-architecture.md.
require 'fast_rspec/minitest/benchmark'
