# frozen_string_literal: true

require 'excon'
require 'fast_rspec/batteries/vcr'

VCR::VersionChecker.new('Excon', Excon::VERSION, '0.25.2').check_version!

module VCR
  module Middleware
    module Excon
      class Request < ::Excon::Middleware::Base
        def request_call(params)
          params[:vcr_request_handler] = handler = RequestHandler.new
          handler.before_request(params)
          super
        end
      end

      class Response < ::Excon::Middleware::Base
        def response_call(params)
          complete_request(params)
          super
        end

        def error_call(params)
          complete_request(params)
          super
        end

        private

        def complete_request(params) = params.delete(:vcr_request_handler)&.after_request(params[:response])
      end

      class RequestHandler < ::VCR::RequestHandler
        attr_reader :request_params, :response_body_reader

        def initialize
          super
          @request_params = nil
          @response_body_reader = nil
          @should_record = false
        end

        def before_request(request_params)
          @request_params = request_params
          @response_body_reader = create_response_body_reader
          handle
        end

        def after_request(response)
          vcr_response = vcr_response_for(response) if response
          if vcr_response && @should_record
            VCR.record_http_interaction(VCR::HTTPInteraction.new(vcr_request, vcr_response))
          end
          invoke_after_request_hook(vcr_response)
        end

        private

        def externally_stubbed? = !::Excon.stub_for(request_params).nil?

        def on_stubbed_by_vcr_request
          headers = (stubbed_response.headers || {}).transform_values do |value|
            value.respond_to?(:join) ? value.join(', ') : value
          end
          # Excon changes the body, so it gets a copy.
          request_params[:response] = { body: stubbed_response.body.dup, headers:,
                                        status: stubbed_response.status.code }
        end

        def on_recordable_request
          @should_record = true
        end

        def create_response_body_reader
          block = request_params[:response_block]
          return NonStreamingResponseBodyReader unless block

          request_params[:response_block] = StreamingResponseBodyReader.new(block)
        end

        def vcr_request
          @vcr_request ||= VCR::Request.new(request_params[:method], ::Excon::Utils.request_uri(request_params),
                                            request_params[:body], request_params[:headers].except('Host'))
        end

        def vcr_response_for(response)
          VCR::Response.new(VCR::ResponseStatus.new(response.fetch(:status), nil), response.fetch(:headers),
                            response_body_reader.read_body_from(response), nil)
        end
      end

      # Stands in for the caller's response block, as Excon keeps no body when there is one.
      class StreamingResponseBodyReader
        def initialize(response_block)
          @response_block = response_block
          @chunks = []
        end

        def call(chunk, remaining_bytes, total_bytes)
          @chunks << chunk
          @response_block.call(chunk, remaining_bytes, total_bytes)
        end

        def read_body_from(response_params) = @chunks.empty? ? response_params[:body] : @chunks.join
      end

      class NonStreamingResponseBodyReader
        def self.read_body_from(response_params) = response_params.fetch(:body)
      end
    end
  end
end
