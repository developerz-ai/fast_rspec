# frozen_string_literal: true

require 'open3'
require 'rbconfig'
require 'tmpdir'

# In processes of their own: a hook cannot be taken out of WebMock again.
class VCRWebMockHookTest < Minitest::Test
  parallelize_me!

  LIB = File.expand_path('../../../lib', __dir__)
  SERVER = <<~RUBY
    require 'socket'
    server = TCPServer.new('127.0.0.1', 0)
    PORT = server.addr[1]
    SERVED = Thread::Queue.new
    Thread.new do
      while (socket = server.accept)
        SERVED << socket.gets
        nil until socket.gets.strip.empty?
        socket.write("HTTP/1.1 200 OK\\r\\nContent-Length: 2\\r\\nConnection: close\\r\\n\\r\\nhi")
        socket.close
      end
    end
    def get(path) = Net::HTTP.get(URI("http://127.0.0.1:\#{PORT}/\#{path}"))
  RUBY

  def test_records_then_replays
    assert_equal 'hi hi 1', run_vcr(<<~RUBY)
      bodies = Array.new(2) { VCR.use_cassette('x') { get('a') } }
      print [*bodies, SERVED.size].join(' ')
    RUBY
  end

  def test_an_unknown_request_explains_itself
    out = run_vcr(<<~RUBY)
      VCR.use_cassette('x', record: :none) do
        get('a')
      rescue VCR::Errors::UnhandledHTTPRequestError => e
        print e.message
      end
    RUBY

    assert_includes out, 'An HTTP request has been made that VCR does not know how to handle:'
    assert_includes out, '- record: :none'
    assert_includes out, 'One or more cassette names registered was not found.'
  end

  def test_stubs_go_before_cassettes_and_ignored_hosts_go_out
    assert_equal 'stub hi 1', run_vcr(<<~RUBY)
      WebMock.stub_request(:get, /a$/).to_return(body: 'stub')
      stubbed = get('a')
      VCR.configuration.ignore_localhost = true
      print [stubbed, get('b'), SERVED.size].join(' ')
    RUBY
  end

  def test_hooks_run_around_a_request
    assert_equal 'before recordable around after hi', run_vcr(<<~RUBY)
      VCR.configure do |c|
        c.before_http_request { |r| print 'before ', r.type, ' ' }
        c.around_http_request { |r| print 'around '; r.proceed; print 'after ' }
      end
      print VCR.use_cassette('x') { get('a') }
    RUBY
  end

  private

  def run_vcr(code)
    Dir.mktmpdir do |dir|
      setup = "VCR.configure { |c| c.cassette_library_dir = #{dir.inspect}; c.hook_into :webmock }\n"
      out, status = Open3.capture2e(RbConfig.ruby, '-W0', "-I#{LIB}/compat", "-I#{LIB}", '-rvcr', '-rwebmock', '-e',
                                    SERVER + setup + code)

      assert_predicate status, :success?, out
      out
    end
  end
end
