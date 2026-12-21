# frozen_string_literal: true

# What `gem 'fast_rspec'` loads through Bundler.require.
require_relative 'fast_rspec/base'

FastRspec.refuse_upstream_runner!
FastRspec::Batteries.expose_constants
require_relative 'fast_rspec/rails/railtie' if defined?(Rails::Railtie)
