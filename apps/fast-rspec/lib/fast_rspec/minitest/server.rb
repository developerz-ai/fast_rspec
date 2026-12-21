# frozen_string_literal: true

require 'drb'
require 'tmpdir'
require_relative '../minitest'

module Minitest
  # Receives the results of a test run in another process, over a Unix socket. The client gets
  # `minitest_start` and `minitest_result` calls.
  class Server
    TOPDIR = "#{Dir.pwd}/".freeze

    attr_accessor :client

    def self.path(pid = Process.pid) = "drbunix:#{Dir.tmpdir}/minitest.#{pid}"

    def self.run(client) = DRb.start_service(path, new(client))

    def self.stop = DRb.stop_service

    def initialize(client)
      self.client = client
    end

    def quit = self.class.stop

    def start = client.minitest_start

    def result(file, klass, method, fails, assertions, time)
      client.minitest_result(file.delete_prefix(TOPDIR), klass, method, fails, assertions, time)
    end

    def report; end
  end
end
