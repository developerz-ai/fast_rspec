# frozen_string_literal: true

require 'fileutils'
require 'io/nonblock'
require 'socket'
require 'tmpdir'
require_relative '../minitest'

module Minitest
  # Receives the results of a test run in another process, over a Unix socket. The client gets
  # `minitest_start` and `minitest_result` calls. Upstream speaks DRb here, which is no default gem
  # since Ruby 3.4; both ends are ours, so a frame of Marshal does. As with DRb, a call returns
  # once the client has handled it. The socket is its owner's alone, and only the reporter's calls
  # are taken.
  class Server
    TOPDIR = "#{Dir.pwd}/".freeze
    CALLS = %i[start result report].freeze

    attr_accessor :client

    def self.path(pid = Process.pid) = "#{Dir.tmpdir}/minitest.#{pid}"

    def self.run(client)
      stop
      FileUtils.rm_f(path)
      @socket = owners_only { UNIXServer.new(path) }
      stopped, @stop = IO.pipe
      @thread = Thread.new(@socket, stopped, new(client)) { |socket, stop, server| server.listen(socket, stop) }
    end

    def self.stop
      return unless @thread

      @stop.close
      @thread.join
      @socket.close
      FileUtils.rm_f(path)
      @socket = @thread = @stop = nil
    end

    def self.owners_only
      mask = File.umask(0o077)
      yield
    ensure
      File.umask(mask)
    end
    private_class_method :owners_only

    def initialize(client)
      self.client = client
    end

    # Serves until +stopped+, a pipe, closes. A run may still be connected then.
    def listen(socket, stopped)
      wires = {}
      loop do
        ready, = IO.select([stopped, socket, *wires.keys])
        break if ready.include?(stopped)

        ready.each do |io|
          next wires[connection = io.accept] = FastRspec::Runner::Wire.new(connection) if io == socket

          wires.delete(io).close unless serve(wires[io])
        end
      end
    ensure
      [stopped, *wires.keys].each(&:close)
    end

    def start = client.minitest_start

    def result(file, klass, method, fails, assertions, time)
      client.minitest_result(file.delete_prefix(TOPDIR), klass, method, fails, assertions, time)
    end

    def report; end

    private

    # One call and its answer; false once the run has hung up.
    def serve(wire)
      wire.io.nonblock = false # or on JRuby, after a select, a read does not wait for the rest of a frame
      name, *args = wire.read_message
      return false unless name

      public_send(name, *args) if CALLS.include?(name)
      wire.send_message([:done])
      true
    rescue FastRspec::Runner::Wire::Closed
      false
    end
  end
end
