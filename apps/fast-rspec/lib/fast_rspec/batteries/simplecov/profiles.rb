# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # Named configuration blocks: `SimpleCov.start 'rails'`.
  class Profiles < Hash
    # In 0.22 :rails was there from the start. In 1.x it is loaded when it is wanted, which leaves the
    # name to a project that defines its own.
    def [](name)
      require_profile(name) if name == :rails && !key?(name)
      super
    end

    def define(name, &blk)
      name = name.to_sym
      raise ConfigurationError, "SimpleCov Profile '#{name}' is already defined" if fetch(name, nil)

      self[name] = blk
    end

    def load(name) = ::SimpleCov.configure(&fetch_proc(name))

    def fetch_proc(name)
      name = name.to_sym
      require_profile(name) unless key?(name)
      fetch(name) { raise ConfigurationError, "Could not find SimpleCov Profile called '#{name}'" }
    end

    private

    # A gem may bring one as simplecov/profiles/<name> or simplecov-profile-<name>.
    def require_profile(name)
      require "simplecov/profiles/#{name}"
    rescue LoadError
      begin
        require "simplecov-profile-#{name}"
      rescue LoadError
        nil # fetch_proc says so
      end
    end
  end
end
