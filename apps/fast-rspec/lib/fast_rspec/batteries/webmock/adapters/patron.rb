# frozen_string_literal: true

module WebMock
  module HttpLibAdapters
    class PatronAdapter < HttpLibAdapter
      OriginalPatronSession = ::Patron::Session
      WITH_BODY = %i[put post patch].freeze

      adapter_for :patron

      class WebMockPatronSession < OriginalPatronSession
        def handle_request(request) = webmock_exchange(request, request.file_name) { super }

        private

        # Patron 1.2 streams `get_file` to disk without going through handle_request.
        def download(request, path) = webmock_exchange(request, path) { super }

        def webmock_exchange(request, path)
          signature = PatronAdapter.build_request_signature(request)
          if (stubbed = PatronAdapter.answer(signature))
            PatronAdapter.save_download(path, stubbed) if path && request.action == :get
            response = PatronAdapter.build_patron_response(stubbed, default_response_charset)
            PatronAdapter.stubbed(signature, stubbed)
            response
          else
            yield.tap { |real| PatronAdapter.performed(signature) { PatronAdapter.build_webmock_response(real) } }
          end
        end
      end

      class << self
        def enable! = replace_constant(::Patron, :Session, WebMockPatronSession)

        def disable! = replace_constant(::Patron, :Session, OriginalPatronSession)

        def build_request_signature(request)
          headers = request.headers
          headers['Authorization'] = Util::Headers.basic_auth_header(request.credentials) if request.credentials
          RequestSignature.new(request.action, request.url, body: body_of(request), headers:)
        end

        # What `get_file` would have written.
        def save_download(path, response)
          File.open(path, 'w') { |file| file.write(response.body) } # rubocop:disable Style/FileWrite -- mocked by upstream's specs
        rescue Errno::EACCES
          raise ArgumentError, 'Unable to open specified file.'
        end

        def build_patron_response(response, charset)
          raise ::Patron::TimeoutError if response.should_timeout

          response.raise_error_if_any
          lines = ["HTTP/1.1 #{response.status[0]} #{response.status[1]}"]
          response.headers&.each { |name, values| Array(values).each { |value| lines << "#{name}: #{value}" } }
          ::Patron::Response.new(+'', response.status[0], 0, lines.join("\r\n"), response.body.dup, charset)
        end

        def build_webmock_response(patron_response)
          reason = patron_response.status_line[%r{\AHTTP/\S+\s+\d{3}\s*([^\r\n]+)}, 1]
          response([patron_response.status, reason], patron_response.headers, patron_response.body)
        end

        private

        def body_of(request)
          return unless WITH_BODY.include?(request.action)
          return uploaded_file(request.file_name) if request.file_name

          request.upload_data ||
            raise(ArgumentError, 'Must provide either data or a filename when doing a PUT or POST')
        end

        def uploaded_file(path)
          File.read(path)
        rescue SystemCallError
          raise ArgumentError, 'Unable to open specified file.'
        end
      end
    end
  end
end
