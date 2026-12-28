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
    #
    # Those of C extensions (pg, trilogy, curl) are only descriptors here, and nothing tells when a worker
    # uses one. They are mentioned before the first fork, if they are still open once Active Record's and
    # Sequel's have been closed. Not those of Redis' clients with hiredis: these connect anew in another process.
    module Connections
      # For an inherited socket, or the TLS session on top of it. Other ways to write use these, such as
      # `puts` and `<<`.
      module Reported
        def write(...) = Connections.report(self) || super
        def write_nonblock(...) = Connections.report(self) || super
        def syswrite(...) = Connections.report(self) || super
      end

      # Only for sockets: `send` is something else to all other objects.
      module Sending
        def send(...) = Connections.report(self) || super
        def sendmsg(...) = Connections.report(self) || super
        def sendmsg_nonblock(...) = Connections.report(self) || super
      end

      class << self
        def applies?
          return false unless Isolation.enabled?(:connections) && FastRspec.configuration.pool == :fork

          sockets = ObjectSpace.each_object(::BasicSocket).select { |socket| !socket.closed? && socket.autoclose? }
          @open = sockets.select { |socket| address(socket) }
          @foreign = foreign(sockets.map(&:fileno))
          @open.any? || @foreign.any?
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
          @others.each { |socket| socket.extend(Sending) }
        end

        def release(_id) = nil

        # In the parent, before a fork.
        def mention_foreign
          left = @foreign.to_h.select { |descriptor, connection| look_at(descriptor) == connection }
          @foreign = nil
          return if left.empty?

          others = left.values.map(&:last).uniq.join(' and one to ')
          Runner.say "a C extension, pg say, has a connection to #{others} open. If tests use it, all workers do " \
                     'so at once: each may get answers meant for another, or wait for ever. Open it when a test ' \
                     'first needs it, or close it once the suite has loaded.'
        end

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

        # By descriptor. The object that pg makes for its own does not close it, and so is none of `ours`.
        def foreign(ours)
          descriptors = Dir.children('/dev/fd').map(&:to_i) - ours
          found = descriptors.to_h { |descriptor| [descriptor, look_at(descriptor)] }.compact
          renewed = redis_servers if found.any?
          found.reject { |_descriptor, (_inode, other)| other.end_with?(*renewed) }
        rescue SystemCallError
          {} # no such directory here
        end

        # How the addresses end to which such clients connect: a host may have another name there. One may have been
        # told to share its connection with other processes. One with sentinels would have to ask them.
        def redis_servers
          clients = Redis.client_classes.flat_map { |client| ObjectSpace.each_object(client).to_a }.uniq
          clients.filter_map do |client|
            server = client.respond_to?(:config) ? client.config : client # as with the redis gem before 5
            next if server.respond_to?(:sentinel?) && server.sentinel?
            next if server.respond_to?(:inherit_socket) ? server.inherit_socket : server.inherit_socket?

            server.path || ":#{server.port}"
          end
        end

        # What tells the connection from others, its number and the other end; nil if there is none.
        def look_at(descriptor)
          return unless File.socket?("/dev/fd/#{descriptor}") # `ruby -d` would show the exception below

          socket = ::BasicSocket.for_fd(descriptor)
          socket.autoclose = false
          other = address(socket) || unix_path(socket)
          [socket.stat.ino, other] if other
        rescue SystemCallError
          nil
        end

        def unix_path(socket)
          other = socket.remote_address
          other.unix_path if other.unix? && other.socktype == ::Socket::SOCK_STREAM && !other.unix_path.empty?
        end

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
