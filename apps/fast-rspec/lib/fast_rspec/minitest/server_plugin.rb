# frozen_string_literal: true

require_relative '../minitest'

module Minitest
  def self.plugin_server_options(opts, _options)
    opts.on('--server=pid', Integer, 'Connect to minitest server w/ pid.') { |pid| @server = pid }
  end

  def self.plugin_server_init(_options)
    return unless @server

    require_relative 'server'
    reporter << ServerReporter.new(@server)
  end

  # Sends every result to the Minitest::Server of process +pid+.
  class ServerReporter < AbstractReporter
    def initialize(pid)
      super()
      @wire = FastRspec::Runner::Wire.new(UNIXSocket.new(Server.path(pid)))
    end

    def start = call(:start)

    def record(result)
      result.failures.map! { |failure| portable(failure) }
      file, = result.source_location
      call(:result, file, result.klass, result.name, result.failures, result.assertions, result.time)
    end

    def report
      call(:report)
      @wire.close
    end

    private

    def call(*message)
      @wire.send_message(message)
      @wire.read_message
    end

    # Exceptions may carry anything in their instance variables; the other side needs the text.
    def portable(failure)
      return failure if failure.is_a?(Skip)
      return bare(failure.class, failure) unless failure.is_a?(UnexpectedError)

      UnexpectedError.new(bare(RuntimeError, failure.error))
    end

    def bare(klass, error) = klass.new(error.message).tap { |copy| copy.set_backtrace(error.backtrace) }
  end
end
