# frozen_string_literal: true

module WebMock
  module HttpLibAdapters
    # Excon can mock itself; one catch-all Excon stub routes everything here.
    class ExconAdapter < HttpLibAdapter
      # Set by Excon or by us on the way to the stub; a new request must not carry them over.
      INTERNAL_PARAMS = %i[expects idempotent instrumentor_name instrumentor response_block
                           __construction_args stack connection response].freeze

      adapter_for :excon

      # Excon hands the stub the merged parameters, but a real request needs a connection built
      # from the original ones.
      module ConstructionArgs
        def new(args = {})
          args.delete(:__construction_args)
          super.tap { |connection| connection.data[:__construction_args] = args }
        end
      end
      ::Excon::Connection.singleton_class.prepend(ConstructionArgs)
      ::Excon::VALID_CONNECTION_KEYS << :__construction_args

      @stub = nil

      class << self
        def enable!
          return if @stub

          @mock_default = ::Excon.defaults[:mock]
          ::Excon.defaults[:mock] = true
          @stub = ::Excon.stub({}) { |params| handle_request(params) }
        end

        def disable!
          return unless @stub

          ::Excon.defaults[:mock] = @mock_default
          ::Excon.stubs.delete(@stub)
          @stub = nil
        end

        def handle_request(params)
          signature = build_request(params)
          stubbed = answer(signature)
          return perform(params, signature) unless stubbed

          stubbed(signature, stubbed)
          excon_response(stubbed)
        end

        def request_params_from(params)
          valid = ::Excon::VALID_REQUEST_KEYS - INTERNAL_PARAMS
          params.slice(*valid)
        end

        def connection_params_from(params) = params.except(*INTERNAL_PARAMS)

        private

        def perform(params, signature)
          args = connection_params_from(params.fetch(:__construction_args))
          connection = ::Excon::Connection.new(args.merge(mock: false))
          real = connection.request(request_params_from(params.merge(mock: false)))
          performed(signature) { response([real.status, real.reason_phrase], real.headers, real.body.dup) }
          real.data
        end

        def build_request(params)
          uri = Util::URI.new(**params.slice(:scheme, :host, :port, :path), query: query_string(params[:query]))
          RequestSignature.new(params[:method] || :get, uri.to_s, body: read_body(params[:body]),
                                                                  headers: params[:headers])
        end

        def query_string(query)
          return query unless query.is_a?(Hash)

          query.flat_map do |name, values|
            next [name.to_s] if values.nil?

            Array(values).map { |value| "#{name}=#{::URI.encode_www_form_component(value)}" }
          end.join('&')
        end

        def read_body(body)
          return body unless body.respond_to?(:read)

          body.read.tap { body.rewind if body.respond_to?(:rewind) }
        end

        def excon_response(response)
          raise ::Excon::Errors::Timeout if response.should_timeout

          response.raise_error_if_any
          { body: response.body, status: response.status[0].to_i, reason_phrase: response.status[1],
            headers: response.headers || {} }
        end
      end
    end
  end
end
