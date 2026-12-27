# frozen_string_literal: true

require 'typhoeus'
require 'fast_rspec/batteries/vcr'

module VCR
  class LibraryHooks
    module Typhoeus
      TYPED_REQUEST = :@__typed_vcr_request
      CHUNKED_BODY = :@chunked_body
      private_constant :TYPED_REQUEST, :CHUNKED_BODY

      class RequestHandler < ::VCR::RequestHandler
        attr_reader :request

        def initialize(request)
          super()
          @request = request
          request.block_connection = false if VCR.turned_on?
        end

        def vcr_request
          @vcr_request ||= VCR::Request.new(request.options.fetch(:method, :get), request.url, request.encoded_body,
                                            request.options.fetch(:headers, {}))
        end

        private

        def externally_stubbed? = ::Typhoeus::Expectation.find_by(request)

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
          message = status.message
          # What Typhoeus says for a mock without any, as a response over HTTP/2 is. With 0 there was no response.
          message ||= status.code == 200 ? 'OK' : 'Mock Reason Phrase' unless status.code.zero?
          status_line = "HTTP/#{stubbed_response.http_version} #{status.code} #{message}\r\n"
          response = ::Typhoeus::Response.new(
            http_version: stubbed_response.http_version, code: status.code, status_message: message,
            body: stubbed_response.body, mock: true, **stubbed_headers(status_line),
            effective_url: stubbed_response.adapter_metadata.fetch('effective_url', request.url)
          )
          response.instance_variable_set(:@first_header_line, status_line)
          response
        end

        def stubbed_headers(status_line)
          headers = (stubbed_response.headers || {}).transform_values do |values|
            values = Array(values) # `recompress` restores Content-Encoding as a string, as upstream does
            values.one? ? values.first : values
          end
          { headers:, response_headers: status_line + headers.map { |name, value| "#{name}: #{value}" }.join("\r\n") }
        end
      end

      class << self
        # Returning false ends the request there.
        def before(request)
          collect_chunks(request) if request.streaming?
          response = RequestHandler.new(request).handle
          return true unless response

          request.on_headers.each { |callback| callback.call(response) }
          request.on_body.each { |callback| callback.call(response.body, response) }
          request.finish(response)
        end

        def complete(response)
          request = response.request
          response.options[:response_body] = request.instance_variable_get(CHUNKED_BODY) if request.streaming?
          return if VCR.library_hooks.disabled?(:typhoeus)

          vcr_response = vcr_response_from(response)
          typed_request = request.send(:remove_instance_variable, TYPED_REQUEST)
          unless request.response.mock
            VCR.record_http_interaction(VCR::HTTPInteraction.new(typed_request, vcr_response))
          end
          VCR.configuration.invoke_hook(:after_http_request, typed_request, vcr_response)
        end

        def vcr_response_from(response)
          VCR::Response.new(VCR::ResponseStatus.new(response.code, response.status_message), response.headers,
                            response.body, response.http_version, { 'effective_url' => response.effective_url })
        end

        private

        # A streamed body is not kept by Typhoeus.
        def collect_chunks(request)
          body = +''
          request.on_body.unshift(proc { |chunk| request.instance_variable_set(CHUNKED_BODY, body << chunk) })
        end
      end

      ::Typhoeus.on_complete { |response| complete(response) }
      ::Typhoeus.before { |request| before(request) }
    end
  end
end

VCR.configuration.after_library_hooks_loaded do
  WebMock::HttpLibAdapters::TyphoeusAdapter.disable! if defined?(WebMock::HttpLibAdapters::TyphoeusAdapter)
end
