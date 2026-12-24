# frozen_string_literal: true

unless defined?(Bundler)
  require_relative '../../fast_rspec/upstream/unasked'
  return if FastRspec::Upstream.goes_first?(__FILE__)
end

ENV['SIMPLECOV_NO_DEFAULTS'] = 'yes, no defaults'
require 'fast_rspec/batteries/simplecov'
