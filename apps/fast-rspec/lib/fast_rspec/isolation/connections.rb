# frozen_string_literal: true

require 'socket'

module FastRspec
  module Isolation
    # TCP connections that the suite has opened while it loaded, to set up a search index say, and
    # that are still open. Forked workers would all write to the same one, and read each other's
    # answers.
    #
    # Net::HTTP, and with it most clients that are built on it, connects anew where its connection is
    # closed, so there a worker closes its copy. Many others notice by themselves that they are in
    # another process. What is left is mentioned once a worker writes to it. Not before that: it may
    # be the parent's alone, as that of a reporter to an editor is.
    module Connections
      # For an inherited socket, or the TLS session on top of it. All other ways to write use these.
      module Reported
        def write(...) = Connections.report(self) || super
        def write_nonblock(...) = Connections.report(self) || super
        def syswrite(...) = Connections.report(self) || super
      end

      class << self
        def applies?
          Isolation.enabled?(:connections) && FastRspec.configuration.pool == :fork && (@open = open_sockets).any?
        end

        # In the parent, which goes on using them.
        def prepare
          @http = http_sockets
          @others = @open - @http
          # Whichever worker takes the byte is the one to say it.
          @turn, turn = IO.pipe
          turn.write('.')
        end

        # The TLS session of a connection must not be closed properly, as that would tell the server.
        def boot(_id)
          @http.each(&:close)
          (@others + sessions).each { |socket| socket.extend(Reported) }
        end

        def release(_id) = nil

        # Always nil. Not to $stderr, which may be what the test looks at.
        def report(socket)
          return unless @turn.read_nonblock(1, exception: false) == '.'

          text = "worker #{Runner.worker_id} writes to a connection to #{address(socket.to_io)} that was open before " \
                 'the workers were started. They share it, so each may get answers meant for another. Open it when a ' \
                 'test first needs it, or close it once the suite has loaded.'
          Runner.say(text, STDERR) # rubocop:disable Style/GlobalStdStream
        rescue IOError, SystemCallError
          nil # a test has closed our pipe
        end

        private

        def open_sockets = ObjectSpace.each_object(::BasicSocket).select { |socket| address(socket) }

        # Of the other end; nil for what is no TCP connection, or none any more.
        def address(socket)
          other = socket.remote_address unless socket.closed?
          other.inspect_sockaddr if other&.ip? && other.socktype == ::Socket::SOCK_STREAM
        rescue SystemCallError, IOError
          nil
        end

        def http_sockets
          return [] unless defined?(::Net::HTTP)

          held = ObjectSpace.each_object(original_net_http).map { |http| http.instance_variable_get(:@socket) }
          held.grep(::Net::BufferedIO).map { |socket| socket.io.to_io } & @open
        end

        # WebMock puts a subclass in its place.
        def original_net_http
          ::Net::HTTP.ancestors.grep(Class).take_while { |ancestor| ancestor != ::Net::Protocol }.last
        end

        def sessions
          return [] if @others.empty? || !defined?(::OpenSSL::SSL::SSLSocket)

          ObjectSpace.each_object(::OpenSSL::SSL::SSLSocket).select { |session| @others.include?(session.to_io) }
        end
      end
    end
  end
end
