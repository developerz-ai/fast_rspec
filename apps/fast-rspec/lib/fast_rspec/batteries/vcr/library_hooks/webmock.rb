# frozen_string_literal: true

require 'fast_rspec/batteries/vcr'
require 'fast_rspec/batteries/webmock'

VCR::VersionChecker.new('WebMock', WebMock.version, '1.8.0').check_version!

WebMock.enable!

module VCR
  class LibraryHooks
    # A global stub decides every request WebMock sees, and its callbacks report the real ones.
    module WebMock
      # The typed request travels on the signature, from the stub to the callbacks.
      TYPED_REQUEST = :@__typed_vcr_request
      DISABLED = :_vcr_webmock_disabled_requests
      private_constant :TYPED_REQUEST, :DISABLED

      module Helpers
        def vcr_request_for(webmock_request)
          VCR::Request.new(webmock_request.method, webmock_request.uri.to_s, webmock_request.body,
                           request_headers_for(webmock_request))
        end

        def vcr_response_for(webmock_response)
          VCR::Response.new(VCR::ResponseStatus.new(*webmock_response.status), webmock_response.headers,
                            webmock_response.body, nil)
        end

        # Excon adds Host itself, which would make its cassettes differ from other clients'. The
        # bundle decides, loaded or not, as cassettes recorded with upstream have it that way.
        def request_headers_for(webmock_request)
          headers = webmock_request.headers
          defined?(::Excon) || Gem.loaded_specs.key?('excon') ? headers&.except('Host') : headers
        end

        def typed_request_for(webmock_request, remove = false) # rubocop:disable Style/OptionalBooleanParameter -- upstream's signature
          if webmock_request.instance_variable_defined?(TYPED_REQUEST)
            reader = remove ? :remove_instance_variable : :instance_variable_get
            return webmock_request.send(reader, TYPED_REQUEST)
          end

          warn <<~WARNING
            WARNING: There appears to be a bug in WebMock's after_request hook
                     and VCR is attempting to work around it. Some VCR features
                     may not work properly.
          WARNING
          Request::Typed.new(vcr_request_for(webmock_request), :unknown)
        end
      end

      class RequestHandler < ::VCR::RequestHandler
        include Helpers

        attr_reader :request

        def initialize(request)
          super()
          @request = request
        end

        private

        def vcr_request = @vcr_request ||= vcr_request_for(request)

        def externally_stubbed?
          WebMock.with_global_hook_disabled(request) { ::WebMock.registered_request?(request) }
        end

        def set_typed_request_for_after_hook(*)
          super
          request.instance_variable_set(TYPED_REQUEST, @after_hook_typed_request)
        end

        def on_unhandled_request
          invoke_after_request_hook(nil)
          super
        end

        def on_stubbed_by_vcr_request
          status = stubbed_response.status
          # Clients may change the body, so they get a copy.
          { body: stubbed_response.body.dup, status: [status.code.to_i, status.message],
            headers: stubbed_response.headers }
        end
      end

      extend Helpers

      class << self
        # While asking WebMock whether anything else stubs the request.
        def with_global_hook_disabled(request)
          global_hook_disabled_requests << request
          yield
        ensure
          global_hook_disabled_requests.delete(request)
        end

        def global_hook_disabled?(request) = global_hook_disabled_requests.include?(request)

        def global_hook_disabled_requests = Thread.current[DISABLED] ||= []

        def record(webmock_request, webmock_response)
          return if VCR.library_hooks.disabled?(:webmock)

          VCR.record_http_interaction(VCR::HTTPInteraction.new(typed_request_for(webmock_request),
                                                               vcr_response_for(webmock_response)))
        end

        def finish(webmock_request, webmock_response)
          return if VCR.library_hooks.disabled?(:webmock)

          typed_request = typed_request_for(webmock_request, true)
          return unless VCR.configuration.has_hooks_for?(:after_http_request)

          VCR.configuration.invoke_hook(:after_http_request, typed_request, vcr_response_for(webmock_response))
        end
      end

      ::WebMock.globally_stub_request do |request|
        RequestHandler.new(request).handle unless global_hook_disabled?(request)
      end
      ::WebMock.after_request(real_requests_only: true) { |request, response| record(request, response) }
      ::WebMock.after_request { |request, response| finish(request, response) }
    end
  end
end

module WebMock # rubocop:disable Style/OneClassPerFile -- the hook's own patch
  class << self
    unless method_defined?(:net_connect_allowed_with_vcr?)
      # VCR decides about real requests, unless it is turned off.
      def net_connect_allowed_with_vcr?(*) = VCR.turned_on? || net_connect_allowed_without_vcr?(*)

      alias net_connect_allowed_without_vcr? net_connect_allowed?
      alias net_connect_allowed? net_connect_allowed_with_vcr?
    end
  end
end
