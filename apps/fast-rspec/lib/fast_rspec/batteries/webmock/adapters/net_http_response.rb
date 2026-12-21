# frozen_string_literal: true

module Net
  # By the time the caller gets a response, its body has been read (for a stub, or for the
  # callbacks). Net::HTTPResponse refuses to stream a body twice; this lets the first
  # `read_body` with a block or destination work as if nothing had been read.
  module WebMockHTTPResponse
    def read_body(dest = nil, &block)
      return super if @webmock_body_delivered

      @webmock_body_delivered = true
      raise ArgumentError, 'both arg and block given for HTTP method' if dest && block
      return @body if @body.nil? || (dest.nil? && block.nil?)

      dest ||= ::Net::ReadAdapter.new(block)
      dest << @body.dup
      @body = dest
    end
  end
end
