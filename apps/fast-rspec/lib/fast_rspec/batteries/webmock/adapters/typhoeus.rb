# frozen_string_literal: true

module WebMock
  module HttpLibAdapters
    # Typhoeus has global callbacks around every request; a `before` callback returning false ends
    # the request there.
    class TyphoeusAdapter < HttpLibAdapter
      TIMINGS = %i[total_time starttransfer_time appconnect_time pretransfer_time connect_time
                   namelookup_time redirect_time].to_h { |name| [name, 0.0] }.freeze

      FORM = 'application/x-www-form-urlencoded'
      # With any of these libcurl sends cookies of its own.
      COOKIE_ENGINE = %i[cookiefile cookiejar cookielist].freeze

      adapter_for :typhoeus

      BEFORE_CALLBACK = proc { |request| TyphoeusAdapter.before(request) }
      AFTER_REQUEST_CALLBACK = proc { |response| TyphoeusAdapter.after(response) }

      class << self
        def enable!
          disable!
          ::Typhoeus.before << BEFORE_CALLBACK
          ::Typhoeus.on_complete << AFTER_REQUEST_CALLBACK
          # Typhoeus' own guard, in case something removes the callback.
          ::Typhoeus::Config.block_connection = true
        end

        def disable!
          ::Typhoeus.before.delete(BEFORE_CALLBACK)
          ::Typhoeus.on_complete.delete(AFTER_REQUEST_CALLBACK)
          ::Typhoeus::Config.block_connection = false
        end

        def before(request)
          # Working out the URL builds a curl handle, so do it once.
          url = request.url
          signature = build_request_signature(request, url)
          request.block_connection = false
          stubbed = answer(signature)
          request.instance_variable_set(:@webmock_request, [signature, !stubbed.nil?])
          return true unless stubbed

          finish(request, stubbed, typhoeus_response(stubbed, url))
          stubbed.raise_error_if_any
          false
        end

        def after(typhoeus_response)
          request = typhoeus_response.request
          signature, stubbed = request.instance_variable_get(:@webmock_request)
          return unless signature # another library's callback answered it before us

          request.instance_variable_set(:@webmock_request, nil)
          if stubbed
            stubbed(signature, build_webmock_response(typhoeus_response))
          else
            performed(signature) { build_webmock_response(typhoeus_response) }
          end
        end

        def build_request_signature(request, url = request.url)
          options = request.options
          headers = options[:headers]
          headers['Authorization'] = Util::Headers.basic_auth_header(options[:userpwd]) if options[:userpwd]
          headers = { **libcurl_headers(options), **headers.transform_keys(&:to_s) }
          body = options[:body]
          body = Util::QueryMapper.values_to_query(body) if body.is_a?(Hash)
          uri = Util::URI.normalize_uri(Util::URI.heuristic_parse(url))
          RequestSignature.new(options[:method] || :get, uri, body:, headers:)
        end

        private

        # What libcurl adds for these options, unless the request has its own.
        def libcurl_headers(options)
          given = options[:headers].keys.map { |name| name.to_s.downcase }
          added = {}
          added['Content-Type'] = FORM if form?(options) && !given.include?('content-type')
          if options[:cookie] && !given.include?('cookie') && COOKIE_ENGINE.none? { |name| options[name] }
            added['Cookie'] = options[:cookie]
          end
          added
        end

        def form?(options)
          body = options[:body]
          return false if !body.is_a?(Hash) || options[:nobody]

          method = (options[:method] || :get).to_sym
          return method == :post if Util::QueryMapper.values_to_query(body).empty?

          !%i[put head].include?(method) && !options[:multipart] && !file_in?(body)
        end

        def file_in?(value)
          case value
          when Hash then value.each_value.any? { |nested| file_in?(nested) }
          when Array then value.any? { |nested| file_in?(nested) }
          else value.respond_to?(:read) && value.respond_to?(:path)
          end
        end

        def build_webmock_response(real)
          response([real.code, real.status_message], real.headers, real.body)
        end

        def finish(request, stubbed, response)
          request.execute_headers_callbacks(response)
          if request.streaming?
            response.options[:response_body] = +''
            stream(request, stubbed, response) unless stubbed.status[0] == 204
          end
          request.finish(response)
        end

        # A handler that returns :abort makes libcurl fail to write the rest.
        def stream(request, stubbed, response)
          aborted = stubbed.pieces.any? do |piece|
            request.on_body.any? { |callback| callback.call(piece.dup, response) == :abort }
          end
          return unless aborted

          response.options[:return_code] = :write_error
          response.mock = false # a mock is a success whatever the return code
        end

        def typhoeus_response(stubbed, url)
          response = ::Typhoeus::Response.new(effective_url: effective_url(url), **TIMINGS, **outcome(stubbed))
          response.mock = :webmock
          response
        end

        def outcome(stubbed)
          if stubbed.should_timeout
            return { code: 0, status_message: '', body: '', headers: {}, return_code: :operation_timedout,
                     response_headers: '' }
          end

          { code: stubbed.status[0], status_message: stubbed.status[1], body: stubbed.body,
            headers: stubbed.headers, return_code: :ok, response_headers: header_block(stubbed) }
        end

        # Bytes, so values in different encodings can sit in one string.
        def header_block(stubbed)
          lines = ["HTTP/1.1 #{stubbed.status[0]} #{stubbed.status[1]}"]
          stubbed.headers&.each { |name, values| Array(values).each { |value| lines << "#{name}: #{value}" } }
          "#{lines.map(&:b).join("\r\n")}\r\n\r\n"
        end

        # As curl reports it: port, query and encoding as given, but a lower-case scheme, no dot
        # segments, "/" for an empty path, and no empty query or fragment.
        def effective_url(url)
          uri = Util::URI.heuristic_parse(url)
          uri.scheme = uri.scheme.downcase
          uri.path = uri.path_without_dot_segments
          uri.path = '/' if uri.path.empty?
          uri.query = nil if uri.query == ''
          uri.fragment = nil if uri.fragment == ''
          uri.to_s.b
        end
      end
    end
  end
end
