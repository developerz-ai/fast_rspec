# frozen_string_literal: true

# What `gem 'fast_rspec'` loads through Bundler.require.
require_relative 'fast_rspec/upstream'
FastRspec::Upstream.replace_runner!

require_relative 'fast_rspec/base'
FastRspec::Batteries.expose_constants

if defined?(Rails::Railtie)
  require_relative 'fast_rspec/rails/railtie'
elsif defined?(Bundler)
  # The first line of a spec_helper comes before Rails does. The Bundler.require of the app then
  # finds this file loaded, so it has to be the call itself that brings the rest.
  Bundler.singleton_class.prepend(Module.new do
    def require(*)
      super.tap { Kernel.require 'fast_rspec/rails/railtie' if defined?(Rails::Railtie) }
    end
  end)
end
