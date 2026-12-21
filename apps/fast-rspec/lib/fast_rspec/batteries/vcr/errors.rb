# frozen_string_literal: true

module VCR
  module Errors
    class Error < StandardError; end

    class AroundHTTPRequestHookError < Error; end
    class CassetteInUseError < Error; end
    class EjectLinkedCassetteError < Error; end
    class InvalidCassetteFormatError < Error; end
    class LibraryVersionTooLowError < Error; end
    class MissingERBVariableError < Error; end
    class NotSupportedError < Error; end
    class TurnedOffError < Error; end
    class UnknownContentEncodingError < Error; end
    class UnregisteredMatcherError < Error; end
    class UnusedHTTPInteractionError < Error; end

    autoload :UnhandledHTTPRequestError, 'fast_rspec/batteries/vcr/unhandled_http_request_error'
  end
end
