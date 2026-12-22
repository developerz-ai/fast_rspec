# frozen_string_literal: true

require 'faraday'
require 'fast_rspec/batteries/vcr'

VCR::VersionChecker.new('Faraday', Faraday::VERSION, '0.7.0').check_version!

module VCR
  module Middleware
    class Faraday
      include Deprecations::Middleware::Faraday

      def initialize(app)
        super
        @app = app
      end

      def call(env)
        VCR.library_hooks.disabled?(:faraday) ? @app.call(env) : RequestHandler.new(@app, env).handle
      end

      def close
        @app.close if @app.respond_to?(:close)
      end

      class RequestHandler < ::VCR::RequestHandler
        attr_reader :app, :env

        def initialize(app, env)
          super()
          @app = app
          @env = env
          @vcr_response = nil
          @finishes_later = false
        end

        def handle
          VCR.library_hooks.exclusive_hook = :faraday
          collect_chunks if streaming?
          super
        ensure
          invoke_after_request_hook(@vcr_response) unless @finishes_later
        end

        private

        def streaming? = env.request.stream_response?

        def vcr_request
          @vcr_request ||= VCR::Request.new(env[:method], env[:url].to_s, raw_body_from(env[:body]),
                                            env[:request_headers])
        end

        def raw_body_from(body)
          return body unless body.respond_to?(:read)

          body.read.tap { body.rewind if body.respond_to?(:rewind) }
        end

        def response_for(response)
          reason = response.reason_phrase if response.respond_to?(:reason_phrase)
          VCR::Response.new(VCR::ResponseStatus.new(response.status, reason), response.headers,
                            raw_body_from(response.body), nil)
        end

        def on_ignored_request
          response = app.call(env)
          @vcr_response = response_for(response)
          response
        end

        def on_stubbed_by_vcr_request
          @vcr_response = stubbed = stubbed_response
          (env[:response_headers] ||= ::Faraday::Utils::Headers.new).update(stubbed.headers || {})
          env.update(status: stubbed.status.code, body: stubbed.body)
          env.request.on_data.call(stubbed.body, stubbed.body.length) if streaming?
          env[:response] = ::Faraday::Response.new.finish(env)
        end

        # With a parallel manager, the response completes after this has returned.
        def on_recordable_request
          @finishes_later = !env[:parallel_manager].nil?
          response = app.call(env)
          response.on_complete do
            env[:body] = @chunks if streaming?
            @vcr_response = response_for(response)
            VCR.record_http_interaction(VCR::HTTPInteraction.new(vcr_request, @vcr_response))
            invoke_after_request_hook(@vcr_response) if @finishes_later
          end
        end

        def invoke_after_request_hook(response)
          super
        ensure
          VCR.library_hooks.exclusive_hook = nil
        end

        # A streamed body is not kept by Faraday.
        def collect_chunks
          on_data = env.request.on_data
          @chunks = +''
          env.request.on_data = proc do |chunk, received_bytes|
            @chunks << chunk
            on_data.call(chunk, received_bytes)
          end
        end
      end
    end
  end
end
