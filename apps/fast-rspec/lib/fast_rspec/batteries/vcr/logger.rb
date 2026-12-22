# frozen_string_literal: true

module VCR
  # What `configuration.debug_logger` receives.
  class Logger
    BODY_PREVIEW = 80

    def initialize(stream)
      @stream = stream
    end

    def log(message, log_prefix, indentation_level = 0)
      @stream.puts("#{'  ' * indentation_level}#{log_prefix}#{message}")
    end

    def request_summary(request, request_matchers)
      parts = [request.method, request.uri]
      parts << request.body.to_s[0, BODY_PREVIEW].inspect if request_matchers.include?(:body)
      parts << request.headers.inspect if request_matchers.include?(:headers)
      "[#{parts.join(' ')}]"
    end

    def response_summary(response) = "[#{response.status.code} #{response.body[0, BODY_PREVIEW].inspect}]"

    module Null
      module_function

      def log(*); end
      def request_summary(*); end
      def response_summary(*); end
    end

    # Messages are given as blocks, so without a debug logger they cost nothing.
    module Mixin
      private

      def logging? = !VCR.configuration.logger.equal?(Null)

      def log(indentation_level = 0)
        VCR.configuration.logger.log(yield, log_prefix, indentation_level) if logging?
      end

      def request_summary(request, request_matchers)
        VCR.configuration.logger.request_summary(request, request_matchers)
      end

      def response_summary(response) = VCR.configuration.logger.response_summary(response)
    end
  end
end
