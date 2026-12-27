# frozen_string_literal: true

module WebMock
  module HttpLibAdapters
    class PatronAdapter < HttpLibAdapter
      OriginalPatronSession = ::Patron::Session
      WITH_BODY = %i[put post patch].freeze

      adapter_for :patron

      class WebMockPatronSession < OriginalPatronSession
        def handle_request(request)
          signature = PatronAdapter.build_request_signature(request)
          if (stubbed = PatronAdapter.answer(signature))
            PatronAdapter.save_download(request.file_name, stubbed) if request.file_name && request.action == :get
            response = PatronAdapter.build_patron_response(stubbed, default_response_charset)
            PatronAdapter.stubbed(signature, stubbed)
            response
          else
            super.tap { |real| PatronAdapter.performed(signature) { PatronAdapter.build_webmock_response(real) } }
          end
        end
      end

      # Patron 1.2 streams responses, `get_file` among them, through these three: the head, pieces
      # of the body, and what the transfer came to.
      module Streams
        private

        def transfer_start(request)
          signature = PatronAdapter.build_request_signature(request)
          stubbed = PatronAdapter.answer(signature)
          @webmock_transfer = (stubbed ? StubbedTransfer : RecordedTransfer).new(signature, stubbed)
          @webmock_transfer.start(request) { super }
        end

        def transfer_read(length, buffer, kept)
          @webmock_transfer.read(length, buffer, kept) { super }
        end

        def transfer_finish
          @webmock_transfer.finish { super }
        end
      end
      WebMockPatronSession.include(Streams) if OriginalPatronSession.method_defined?(:stream)

      class StubbedTransfer
        def initialize(signature, stubbed)
          @signature = signature
          @stubbed = stubbed
          @pieces = stubbed.pieces.map(&:b).reject(&:empty?)
          @delivered = 0
        end

        def start(request)
          PatronAdapter.raise_if_wanted(@stubbed)
          @request = request
          [@stubbed.status[0], request.url, 0, "#{PatronAdapter.head_of(@stubbed)}\r\n\r\n"]
        end

        # Into the buffer after what is kept there. Gives the number of bytes, nil at the end.
        def read(length, buffer, kept)
          piece = @pieces.shift
          return unless piece

          if length && piece.bytesize > length
            @pieces.unshift(piece.byteslice(length..))
            piece = piece.byteslice(0, length)
          end
          buffer.force_encoding(Encoding::BINARY)
          buffer.replace(buffer.byteslice(0, kept) + piece)
          @delivered += piece.bytesize
          piece.bytesize
        end

        # Bytes down, bytes up, timings, whether the body was read to its end, trailers.
        def finish
          PatronAdapter.stubbed(@signature, @stubbed)
          [@delivered, @signature.serialized_body.to_s.bytesize, {}, @pieces.empty?, '']
        end
      end

      class RecordedTransfer
        def initialize(signature, _stubbed)
          @signature = signature
          @body = +'' # which takes on the encoding of what is not ASCII
        end

        def start(_request)
          @head = yield
        end

        def read(_length, buffer, kept)
          yield.tap { |size| @body << buffer.byteslice(kept, size).b if size && CallbackRegistry.any_callbacks? }
        end

        def finish
          yield.tap do
            PatronAdapter.performed(@signature) do
              status, url, _redirects, header_data = @head
              head = ::Patron::Response.new(url:, status:, header_data:, body: '')
              PatronAdapter.build_webmock_response(head, @body)
            end
          end
        end
      end

      class << self
        def enable! = replace_constant(::Patron, :Session, WebMockPatronSession)

        def disable! = replace_constant(::Patron, :Session, OriginalPatronSession)

        def build_request_signature(request)
          headers = request.headers.to_h { |name, value| [name.to_s, value] } # a copy: the request's are sent
          headers['Authorization'] = Util::Headers.basic_auth_header(request.credentials) if request.credentials
          body = body_of(request)
          RequestSignature.new(request.action, request.url, body:, serialized_body: contents(body, headers), headers:)
        end

        # What `get_file` would have written.
        def save_download(path, response)
          File.open(path, 'w') { |file| file.write(response.body) } # rubocop:disable Style/FileWrite -- mocked by upstream's specs
        rescue Errno::EACCES
          raise ArgumentError, 'Unable to open specified file.'
        end

        def build_patron_response(response, charset)
          raise_if_wanted(response)
          head = head_of(response)
          return ::Patron::Response.new(+'', response.status[0], 0, head, response.body.dup, charset) unless keywords?

          ::Patron::Response.new(url: +'', status: response.status[0], header_data: head, body: response.body.dup,
                                 default_charset: charset)
        end

        # Response.new takes them since 1.2.
        def keywords?
          ::Patron::Response.instance_method(:initialize).parameters.any? { |kind, _| kind == :keyreq }
        end

        def raise_if_wanted(response)
          raise ::Patron::TimeoutError if response.should_timeout

          response.raise_error_if_any
        end

        def head_of(response)
          lines = ["HTTP/1.1 #{response.status[0]} #{response.status[1]}"]
          response.headers&.each { |name, values| Array(values).each { |value| lines << "#{name}: #{value}" } }
          lines.join("\r\n")
        end

        def build_webmock_response(patron_response, body = patron_response.body)
          reason = patron_response.status_line[%r{\AHTTP/\S+\s+\d{3}\s*([^\r\n]+)}, 1]
          response([patron_response.status, reason], patron_response.headers, body)
        end

        private

        def body_of(request)
          return unless WITH_BODY.include?(request.action)
          return uploaded_file(request.file_name) if request.file_name

          request.upload_data ||
            raise(ArgumentError, 'Must provide either data or a filename when doing a PUT or POST')
        end

        # What of a file or stream gets sent: all of one with a path, which Patron opens itself, and the
        # rest of another.
        def contents(body, headers)
          return if !body.respond_to?(:read) || body.is_a?(String)
          return File.binread(body.to_path) if body.respond_to?(:to_path) && body.to_path

          Util::UploadBody.sent(body, headers)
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
