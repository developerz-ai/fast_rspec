# frozen_string_literal: true

require 'fast_rspec/batteries/vcr/middleware/faraday'

module VCR
  class LibraryHooks
    # Puts the middleware into every Faraday connection, right before the adapter.
    module Faraday
      module BuilderClassExtension
        def new(...) = super.extend(BuilderInstanceExtension)
      end

      module BuilderInstanceExtension
        def lock!(*)
          insert_vcr_middleware
          super
        end

        private

        def insert_vcr_middleware
          return if handlers.any? { |handler| handler.klass == Middleware::Faraday }

          adapter_index = handlers.index { |handler| handler.klass < ::Faraday::Adapter } || handlers.size
          warn_about_after_adapter_middleware(handlers.drop(adapter_index + 1))
          insert_before(adapter_index, Middleware::Faraday)
        end

        def warn_about_after_adapter_middleware(handlers)
          return if handlers.empty?

          warn 'WARNING: The Faraday connection stack contains middleware after the HTTP adapter ' \
               "(#{handlers.map(&:inspect).join(', ')}). This is a non-standard configuration and VCR may not " \
               'be able to record the HTTP requests made through this Faraday connection.'
        end
      end

      (defined?(::Faraday::RackBuilder) ? ::Faraday::RackBuilder : ::Faraday::Builder).extend(BuilderClassExtension)
    end
  end
end
