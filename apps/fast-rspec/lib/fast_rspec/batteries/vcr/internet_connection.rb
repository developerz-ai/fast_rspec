# frozen_string_literal: true

module VCR
  module Ping
    module_function

    def pingecho(host, timeout = 5, service = 'echo')
      require 'socket'
      require 'timeout'
      Timeout.timeout(timeout) { TCPSocket.new(host, service).close }
      true
    rescue Errno::ECONNREFUSED
      true # somebody answered
    rescue StandardError
      false
    end
  end

  module InternetConnection
    EXAMPLE_HOST = 'example.com'

    module_function

    def available?
      return @available if defined?(@available)

      @available = Ping.pingecho(EXAMPLE_HOST, 1, 80)
    end
  end
end
