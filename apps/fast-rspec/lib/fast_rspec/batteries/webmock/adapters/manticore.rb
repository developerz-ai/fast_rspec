# frozen_string_literal: true

module WebMock
  module HttpLibAdapters
    # JRuby's Apache HttpClient wrapper.
    class ManticoreAdapter < HttpLibAdapter
      OriginalManticoreClient = ::Manticore::Client

      adapter_for :manticore

      class StubbedTimeoutResponse < ::Manticore::StubbedResponse
        def call
          @handlers[:failure].call(::Manticore::ConnectTimeout.new('Too slow (mocked timeout)'))
        end
      end

      class WebMockManticoreClient < OriginalManticoreClient
        def request(klass, url, options = {}, &)
          headers = options[:headers]&.transform_values { |value| value.is_a?(Array) ? value.join(', ') : value }
          options = options.merge(headers:) if headers
          super(klass, Util::URI.normalize_uri(url).to_s, options, &)
        end

        private

        def response_object_for(request, context, &)
          signature = ManticoreAdapter.build_request_signature(request, context)
          stubbed = ManticoreAdapter.answer(signature)
          return replay(signature, stubbed) if stubbed

          ::Manticore::Response.new(self, request, context, &).on_complete do |real|
            ManticoreAdapter.performed(signature) { ManticoreAdapter.build_webmock_response(real) }
          end
        end

        def replay(signature, stubbed)
          stubbed.raise_error_if_any
          ManticoreAdapter.build_manticore_response(stubbed).on_success { ManticoreAdapter.stubbed(signature, stubbed) }
        end
      end

      class << self
        def enable! = install(WebMockManticoreClient)

        def disable! = install(OriginalManticoreClient)

        def build_request_signature(request, context)
          headers = request.headers.to_h { |name, value| [name, values_of(name, value)] }
          credentials = context.get_credentials_provider&.get_credentials(::Manticore::Client::AuthScope::ANY)
          if credentials
            user = credentials.get_user_name
            headers['Authorization'] = Util::Headers.basic_auth_header(user, credentials.get_password)
          end
          RequestSignature.new(request.method, request.uri.to_s, body: body_of(request), headers:)
        end

        def build_manticore_response(stubbed)
          return StubbedTimeoutResponse.new if stubbed.should_timeout

          ::Manticore::StubbedResponse.stub(code: stubbed.status[0], body: stubbed.body, headers: stubbed.headers,
                                            cookies: {})
        end

        def build_webmock_response(real)
          response([real.code, real.message], real.headers, readable_body(real))
        end

        private

        def install(client)
          replace_constant(::Manticore, :Client, client)
          ::Manticore.instance_variable_set(:@manticore_facade, client.new)
        end

        # One string for all values of a header. The commas of a User-Agent are part of its text.
        def values_of(name, value)
          return value if !value.include?(',') || name.casecmp?('User-Agent')

          value.split(',').map(&:strip)
        end

        def body_of(request)
          return unless request.respond_to?(:entity) && request.entity

          ::Manticore::EntityConverter.new.read_entity(request.entity)
        end

        # A streamed body is gone by now.
        def readable_body(real)
          real.body
        rescue ::Manticore::StreamClosedException
          nil
        end
      end
    end
  end
end
