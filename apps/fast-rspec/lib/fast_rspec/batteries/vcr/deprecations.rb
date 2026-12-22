# frozen_string_literal: true

module VCR
  def config(&)
    warn 'WARNING: `VCR.config` is deprecated.  Use VCR.configure instead.'
    configure(&)
  end

  def self.const_missing(name)
    return super unless name == :Config

    warn 'WARNING: `VCR::Config` is deprecated.  Use VCR.configuration instead.'
    configuration
  end

  class Cassette
    def self.const_missing(name)
      return super unless name == :MissingERBVariableError

      warn 'WARNING: `VCR::Cassette::MissingERBVariableError` is deprecated.  ' \
           'Use `VCR::Errors::MissingERBVariableError` instead.'
      Errors::MissingERBVariableError
    end
  end

  class Configuration
    def stub_with(*)
      warn 'WARNING: `VCR.configure { |c| c.stub_with ... }` is deprecated. ' \
           'Use `VCR.configure { |c| c.hook_into ... }` instead.'
      hook_into(*)
    end
  end

  module Deprecations
    module Middleware
      module Faraday
        def initialize(*)
          super()
          return unless block_given?

          Kernel.warn "WARNING: Passing a block to `VCR::Middleware::Faraday` is deprecated. \n" \
                      'As of VCR 2.0, you need to wrap faraday requests in VCR.use_cassette, just like with ' \
                      'any other library hook.'
        end
      end
    end
  end
end
