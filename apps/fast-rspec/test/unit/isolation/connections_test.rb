# frozen_string_literal: true

require 'openssl'
require 'socket'
require 'test_helper'
require_relative '../rspec_core/support/command'

# Connections that are open when the workers are forked.
class IsolationConnectionsTest < Minitest::Test
  include RSpecCore::Command

  # The parent goes on using its connection.
  PARENT = <<~RUBY
    LISTENER = Class.new { def stop(_) = puts(CLIENT.call('/parent')) }.new
    RSpec.configure { |config| config.reporter.register_listener(LISTENER, :stop) }
  RUBY

  # Three groups that ask at the same time, each for something of its own.
  ASKING = <<~RUBY
    3.times do |i|
      RSpec.describe("g\#{i}") do
        it('gets its own answers') { 40.times { |n| expect(CLIENT.call("/\#{i}/\#{n}")).to eq "/\#{i}/\#{n}" } }
      end
    end
  RUBY

  # Clients that do not notice that they are in another process.
  PLAIN = <<~RUBY
    require 'openssl'
    SOCKET = TCPSocket.new('127.0.0.1', PORT)
    CONNECTION = TLS ? OpenSSL::SSL::SSLSocket.new(SOCKET).tap(&:connect) : SOCKET
    CLIENT = lambda do |path|
      CONNECTION.write("GET \#{path} HTTP/1.1\\r\\n\\r\\n")
      CONNECTION.gets("\\r\\n\\r\\n")
      CONNECTION.read(path.size)
    end
  RUBY

  def setup
    skip 'threads share a client as they do on upstream' unless Process.respond_to?(:fork)
  end

  def test_workers_do_not_share_the_connections_of_net_http
    with_servers do |port, tls, connections|
      result = run_against(port, tls, <<~RUBY, ASKING + PARENT)
        require 'net/http'
        HTTP = Net::HTTP.start('127.0.0.1', PORT, use_ssl: TLS, verify_mode: 0)
        HTTP.keep_alive_timeout = 60 # or it connects anew after 2 s
        CLIENT = ->(path) { HTTP.get(path).body }
        CLIENT.call('/index')
      RUBY

      assert_includes result.out, '3 examples, 0 failures'
      assert_includes result.out, '/parent'
      assert_equal [4, ''], [connections.size, result.err]
    end
  end

  def test_other_connections_are_mentioned_when_workers_use_them
    with_servers do |port, tls|
      writing = "4.times { |i| RSpec.describe(i.to_s) { it('a') { sleep 0.1; CONNECTION.write('GET /') rescue nil } } }"
      result = run_against(port, tls, PLAIN, writing)

      assert_equal 1, (result.out + result.err).scan("writes to a connection to 127.0.0.1:#{port} that was open").size
    end
  end

  # Ways to write that only sockets have.
  def test_connections_are_mentioned_however_they_are_written_to
    with_server do |port|
      ["send('GET /', 0)", "sendmsg('GET /')", "sendmsg_nonblock('GET /')"].each do |way|
        result = run_against(port, false, PLAIN, "4.times { |i| RSpec.describe(i.to_s) { it('a') { SOCKET.#{way} } } }")

        assert_equal 1, (result.out + result.err).scan("writes to a connection to 127.0.0.1:#{port}").size, way
      end
    end
  end

  # That is all there is to see of one that a C extension has made: a descriptor, and with pg an object
  # that leaves it open.
  def test_connections_of_c_extensions_are_mentioned_before_the_workers_start
    with_servers do |port, tls|
      result = run_against(port, tls, "#{PLAIN}SOCKET.autoclose = false\n", "#{ASKING.sub('40', '0')}#{PARENT}")

      assert_equal 1, result.err.scan(/^fast_rspec: a C extension, .* connection to 127\.0\.0\.1:#{port} open\. /).size
      assert_includes result.out, '/parent'
    end
  end

  # As redis-client does. With hiredis there is only a descriptor to see.
  REDIS = <<~RUBY
    SOCKET.autoclose = false
    class RedisClient
      BasicMiddleware = Class.new
      Config = Struct.new(:port, :inherit_socket, :sentinel?) do
        def path = nil
        def port = sentinel? ? raise('This would ask the sentinels') : self[:port]
      end
      attr_reader :config
      def self.register(_) = nil
      def initialize(*config) = @config = Config.new(*config)
    end
  RUBY

  def test_connections_of_clients_that_connect_anew_in_another_process_are_not_mentioned
    with_server do |port|
      { 'PORT, false' => 0, 'PORT, true' => 1, '1, false' => 1, 'PORT, false, true' => 1 }.each do |config, times|
        client = "#{PLAIN}#{REDIS}CLIENT_OF_REDIS = RedisClient.new(#{config})\n"
        result = run_against(port, false, client, ASKING.sub('40', '0'))

        assert_includes result.out, '3 examples, 0 failures'
        assert_equal times, result.err.scan('fast_rspec: a C extension').size, config
      end
    end
  end

  # What only the parent uses, as a reporter does, is no worker's business.
  def test_a_connection_of_the_parents_is_not_mentioned
    with_servers do |port, tls|
      result = run_against(port, tls, PLAIN, "4.times { |i| RSpec.describe(i.to_s) { it('a') {} } }\n#{PARENT}")

      assert_includes result.out, '/parent'
      assert_equal '', result.err
    end
  end

  private

  def run_against(port, tls, client, groups)
    run_spec("PORT = #{port}\nTLS = #{tls}\n#{client}#{groups}",
             env: { 'FAST_RSPEC_WORKERS' => '3', 'FAST_RSPEC_CONFIRM' => '0' })
  end

  # One that speaks plain HTTP, one with TLS.
  def with_servers
    with_server { |port, connections| yield port, false, connections }
    with_server(certificate) { |port, connections| yield port, true, connections }
  end

  # Answers each request with its path, over a connection that stays open. Yields the port and a list with
  # an entry for each connection.
  def with_server(tls = nil)
    tcp = TCPServer.new('127.0.0.1', 0)
    server = tls ? OpenSSL::SSL::SSLServer.new(tcp, tls) : tcp
    connections = Thread::Queue.new
    thread = Thread.new { loop { Thread.new(server.accept) { |client| (connections << 1) && answer(client) } } }
    yield tcp.addr[1], connections
  ensure
    thread&.kill
    tcp&.close
  end

  def answer(client)
    while (request = client.gets("\r\n\r\n"))
      path = request.split[1]
      sleep 0.002
      client.write("HTTP/1.1 200 OK\r\nContent-Length: #{path.size}\r\n\r\n#{path}")
    end
  rescue SystemCallError, IOError, OpenSSL::SSL::SSLError
    nil
  end

  def certificate
    key = OpenSSL::PKey::RSA.new(2048)
    name = OpenSSL::X509::Name.parse('/CN=127.0.0.1')
    certificate = OpenSSL::X509::Certificate.new
    certificate.version = 2
    certificate.serial = 1
    certificate.subject = certificate.issuer = name
    certificate.public_key = key.public_key
    certificate.not_before = Time.now - 60
    certificate.not_after = Time.now + 3600
    certificate.sign(key, 'SHA256')
    OpenSSL::SSL::SSLContext.new.tap { |context| context.add_certificate(certificate, key) }
  end
end
