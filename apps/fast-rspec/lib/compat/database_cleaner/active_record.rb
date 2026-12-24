# frozen_string_literal: true

unless defined?(Bundler)
  require_relative '../../fast_rspec/upstream/unasked'
  return if FastRspec::Upstream.goes_first?(__FILE__)
end

require 'fast_rspec/batteries/database_cleaner/active_record'
