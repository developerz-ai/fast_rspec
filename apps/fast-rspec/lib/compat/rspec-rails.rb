# frozen_string_literal: true

unless defined?(Bundler)
  require_relative '../fast_rspec/upstream/unasked'
  return if FastRspec::Upstream.goes_first?(__FILE__)
end

# Loaded by Bundler.require in upstream apps, for its Railtie: ours is part of the gem itself.
require 'fast_rspec/base'
require 'fast_rspec/rspec/rails/feature_check'
