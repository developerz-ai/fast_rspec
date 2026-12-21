# frozen_string_literal: true

require 'fileutils'
require 'socket'
require 'tmpdir'
require_relative '../minitest'

module Minitest
  # Receives the results of a test run in another process, over a Unix socket. The client gets
  # `minitest_start` and `minitest_result` calls. Upstream speaks DRb here, which is no default gem
  # since Ruby 3.4; both ends are ours, so a frame of Marshal does.
  class Server
    TOPDIR = "#{Dir.pwd}/".freeze

    attr_accessor :client

    def self.path(pid = Process.pid) = "#{Dir.tmpdir}/minitest.#{pid}"

    def self.run(client)
      stop
      FileUtils.rm_f(path)
      @socket = UNIXServer.new(path)
      server = new(client)
      @thread = Thread.new { server.listen(@socket) }
    end

    def self.stop
      @socket&.close
      @thread&.join
      FileUtils.rm_f(path)
      @socket = @thread = nil
    end

    def initialize(client)
      self.client = client
    end

    # One run at a time connects, sends its calls and hangs up.
    def listen(socket)
      while (connection = accept(socket))
        wire = FastRspec::Runner::Wire.new(connection)
        while (call = wire.read_message)
          public_send(*call)
        end
        connection.close
      end
    end

    def start = client.minitest_start

    def result(file, klass, method, fails, assertions, time)
      client.minitest_result(file.delete_prefix(TOPDIR), klass, method, fails, assertions, time)
    end

    def report; end

    private

    def accept(socket)
      socket.accept
    rescue IOError, Errno::EBADF # stopped
      nil
    end
  end
end
