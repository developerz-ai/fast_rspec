# frozen_string_literal: true

require 'open3'
require 'rbconfig'

# These clients are not in our bundle: this runs where the oracle of WebMock 6 installed them. CI sets
# FAST_RSPEC_REQUIRE_CLIENTS=1 there, so a missing one fails rather than skips.
class WebMockClientsTest < Minitest::Test
  parallelize_me!

  LIB = File.expand_path('../../../lib', __dir__)
  ORACLE_GEMS = File.expand_path("../../../../../tmp/bundle/oracle-webmock-6/lib/#{RUBY_ENGINE}/" \
                                 "#{RbConfig::CONFIG['ruby_version']}", __dir__)

  # Answers with the request's X-Id header, the lines in X-Head among its own, and what X-Trailer has after the body.
  SERVER = <<~RUBY
    def answer(head, id)
      lines = ['HTTP/1.1 200 OK', 'Connection: close', *head[/^X-Head: (.*)\\r$/i, 1]&.split('|')]
      trailer = head[/^X-Trailer: (.*)\\r$/i, 1]
      lines << (trailer ? 'Transfer-Encoding: chunked' : "Content-Length: \#{id.size}")
      body = trailer ? "\#{id.size.to_s(16)}\\r\\n\#{id}\\r\\n0\\r\\n\#{trailer}\\r\\n\\r\\n" : id
      "\#{lines.join("\\r\\n")}\\r\\n\\r\\n\#{body unless head.start_with?('HEAD')}"
    end
    server = TCPServer.new('127.0.0.1', 0)
    URL = "http://127.0.0.1:\#{server.addr[1]}/"
    Thread.new do
      loop do
        Thread.new(server.accept) do |socket|
          head = socket.gets("\\r\\n\\r\\n")
          socket.read(head[/^Content-Length: (\\d+)/i, 1].to_i)
          socket.write(answer(head, head[/^X-Id: (.*)\\r$/i, 1].to_s))
          socket.close
        end
      end
    end
    WebMock.allow_net_connect!
  RUBY

  # The thread of the first request comes last.
  def test_async_requests_of_httpclient_that_differ_in_a_header_alone
    out = run_with('httpclient', <<~RUBY)
      #{SERVER}
      second_sent = Queue.new
      HTTPClient.prepend(Module.new do
        define_method(:do_get_stream) do |request, *others|
          second_sent.pop(timeout: 10) if request.header['X-Id'] == %w[one]
          super(request, *others).tap { second_sent << true }
        end
      end)
      client = HTTPClient.new
      sent = %w[one two].map { |id| client.get_async(URL, nil, 'X-Id' => id) }
      print(sent.map { |connection| connection.pop.content.read })
    RUBY

    assert_equal '["one", "two"]', out
  end

  def test_the_body_of_an_async_request_of_httpclient_that_is_a_file
    out = run_with('httpclient', <<~RUBY)
      #{SERVER}
      WebMock.after_request { |signature, _| print signature.body }
      Tempfile.create do |file|
        file.write('content')
        file.rewind
        HTTPClient.new.post_async(URL, file).async_thread.join
      end
    RUBY

    assert_equal 'content', out
  end

  # The body is more than a pipe holds. HTTPClient then gets an EPIPE, with WebMock 6.0.0 and without any.
  def test_an_async_response_of_httpclient_that_is_closed_unread
    out = run_with('httpclient', <<~RUBY)
      #{SERVER}
      Thread.report_on_exception = false # the server's gets an ECONNRESET
      WebMock.after_request { print 'called' }
      connection = HTTPClient.new.get_async(URL, nil, 'X-Id' => 'x' * 1_000_000)
      connection.pop.content.close
      print connection.async_thread.join(10) ? (connection.pop rescue $!.class) : 'stuck'
    RUBY

    assert_equal 'Errno::EPIPE', out
  end

  # The callbacks get the body, and the caller still has all of it to read, as HTTPClient hands it out.
  def test_an_async_response_of_httpclient_that_is_read_late
    out = run_with('httpclient', <<~RUBY)
      #{SERVER}
      WebMock.after_request { |_, response| print response.body.size }
      client = HTTPClient.new
      sent = [1_000_000, 5].map { |size| client.get_async(URL, nil, 'X-Id' => 'x' * size) }
      bodies = sent.map(&:pop).reverse.map { |response| response.content.read }
      sent.each(&:join)
      print bodies.map { |body| [body.size, body.encoding == Encoding.default_external] }
    RUBY

    assert_equal '51000000[[5, true], [1000000, true]]', out
  end

  # One that fetches a token, for example. Each request goes through all filters once.
  def test_a_filter_of_httpclient_that_sends_a_request_itself
    out = run_with('httpclient', <<~RUBY)
      WebMock.stub_request(:get, /a.com/)
      client = HTTPClient.new
      seen = []
      nested = Object.new
      nested.define_singleton_method(:filter_request) { |request| seen << request.header.request_uri.path }
      nested.define_singleton_method(:filter_response) do |request, _response|
        client.get('http://a.com/token') if request.header.request_uri.path == '/page'
        nil
      end
      client.request_filter << nested
      WebMock.allow_net_connect!
      client.get('http://a.com/page')
      print seen, client.request_filter.collect.class
    RUBY

    assert_equal '["/page", "/token"]Enumerator', out
  end

  def test_the_filters_of_httpclient_without_a_block
    out = run_with('httpclient', <<~RUBY)
      #{SERVER}
      client = HTTPClient.new
      looking = Object.new
      looking.define_singleton_method(:filter_request) { |_request| nil }
      looking.define_singleton_method(:filter_response) do |_request, _response|
        filters = client.request_filter
        print [filters.each, filters.collect, filters.reject].map { |all| [all.class, all.with_index.to_a.size] }.uniq
      end
      client.request_filter << looking
      client.get(URL)
    RUBY

    assert_equal '[[Enumerator, 3]]', out
  end

  # WebMock 6.0.0 records the same: bytes, as many as the header says, but all of a file, which Patron opens.
  def test_what_patron_sends_of_a_stream
    out = run_with('patron', <<~RUBY)
      require 'zlib'
      WebMock.stub_request(:put, 'a.com')
      WebMock.after_request { |signature, _| print signature.serialized_body.then { |body| [body.size, body.encoding == Encoding::BINARY] } }
      Tempfile.create do |file|
        file.write('héllo')
        file.rewind
        [StringIO.new('héllo'), Zlib::GzipReader.new(StringIO.new(Zlib.gzip('héllo'))), file].each do |body|
          Patron::Session.new.put('http://a.com', body, 'content-length' => '3')
          print body.read
        end
      end
    RUBY

    assert_equal '[3, true]héllo[3, true]héllo[6, true]héllo', out
  end

  # WebMock 6.0.0 calls the same blocks in the same order: `on_body` gets an empty body, and only with a multi.
  def test_what_curb_calls_for_a_request_that_times_out
    out = run_with('curb', <<~RUBY)
      WebMock.stub_request(:get, 'a.com').to_timeout
      seen = []
      easy = Curl::Easy.new('http://a.com')
      easy.on_progress { |*| seen << :progress }
      easy.on_header { |line| seen << line; line.bytesize }
      easy.on_body { |data| seen << data; data.bytesize }
      easy.on_complete { |_easy| seen << :complete }
      easy.on_failure { |_easy, (error, _message)| seen << error }
      Curl::Multi.new.tap { |multi| multi.add(easy) }.perform
      seen << :alone
      easy.perform rescue seen << $!.class
      print seen
    RUBY

    assert_equal '[:progress, "", :complete, Curl::Err::TimeoutError, :alone, Curl::Err::TimeoutError]', out
  end

  def test_what_curb_hands_out_may_be_changed
    out = run_with('curb', <<~RUBY)
      WebMock.stub_request(:get, 'a.com').to_return(body_chunks: %w[ab cd])
      seen = []
      easy = Curl::Easy.new('http://a.com')
      easy.on_body { |data| seen << data.force_encoding('UTF-8'); data.bytesize }
      2.times { easy.perform }
      print seen
    RUBY

    assert_equal '["ab", "cd", "ab", "cd"]', out
  end

  # WebMock 6.0.0 records the same.
  def test_the_commas_in_a_header_of_manticore
    skip 'Manticore is for JRuby' unless RUBY_ENGINE == 'jruby'

    out = run_with('manticore', <<~RUBY)
      WebMock.stub_request(:get, 'a.com')
      WebMock.after_request { |signature, _| print signature.headers.slice('User-Agent', 'Accept') }
      Manticore.get('http://a.com', headers: { 'User-Agent' => 'one (two, three)', 'Accept' => 'a/b,c/d' }).call
    RUBY

    assert_equal '{"User-Agent" => "one (two, three)", "Accept" => ["a/b", "c/d"]}', out
  end

  # Its adapter is its own, built on ours.
  def test_httpx
    out = run_with('httpx', <<~RUBY)
      require 'httpx/adapters/webmock'
      WebMock.enable!
      #{SERVER}
      WebMock.after_request { |signature, response| print signature.uri.host, '=', response.body, ' ' }
      WebMock.stub_request(:post, 'a.com').with(body: { 'a' => 'b c' }).to_return(body: 'stub')
      WebMock.stub_request(:get, 'b.com').to_timeout
      HTTPX.post('http://a.com', form: { a: 'b c' }).to_s
      HTTPX.get(URL, headers: { 'X-Id' => 'real' }).to_s
      print HTTPX.get('http://b.com').error.class, ' '
      WebMock.disable_net_connect!
      begin
        HTTPX.get(URL)
      rescue WebMock::NetConnectNotAllowedError
        print 'refused'
      end
    RUBY

    assert_equal 'a.com=stub 127.0.0.1=real b.com= HTTPX::RequestTimeoutError refused', out
  end

  def test_a_form_a_file_and_a_stream_of_the_http_gem
    out = run_with('http', <<~RUBY)
      WebMock.stub_request(:post, 'a.com').with(body: { 'a' => 'b c' }).to_return(body: 'form ')
      WebMock.stub_request(:post, 'b.com').with { |request| request.body.include?('content') }.to_return(body: 'file ')
      WebMock.stub_request(:post, 'c.com').with(body: 'content').to_return(body: 'stream')
      print HTTP.post('http://a.com', form: { a: 'b c' })
      print HTTP.post('http://b.com', form: { a: HTTP::FormData::Part.new('content', filename: 'a.txt') })
      print HTTP.post('http://c.com', body: StringIO.new('content'))
    RUBY

    assert_equal 'form file stream', out
  end

  # In this order, with two cookies as two, as WebMock 6.0.0 has them: a cassette recorded anew is the same.
  def test_the_headers_of_a_real_response_of_excon
    out = run_with('excon', <<~RUBY)
      #{SERVER}
      WebMock.after_request { |_, response| print response.headers.except('Connection') }
      Excon.get(URL, headers: { 'X-Head' => 'Set-Cookie: a=1|Set-Cookie: b=2|X-One: 1' })
    RUBY

    assert_equal '{"X-One" => "1", "Content-Length" => "0", "Set-Cookie" => ["a=1", "b=2"]}', out
  end

  def test_the_trailers_of_a_real_response_of_curb
    out = run_with('curb', <<~RUBY)
      #{SERVER}
      WebMock.after_request { |_, response| print response.status, response.headers.except('Connection') }
      Curl::Easy.new(URL) { |easy| easy.headers = { 'X-Id' => 'body', 'X-Trailer' => 'X-End: yes' } }.perform
    RUBY

    assert_equal '[200, "OK"]{"Transfer-Encoding" => "chunked", "X-End" => "yes"}', out
  end

  def test_the_headers_of_a_real_response_of_async_http
    out = run_with('async/http/internet', <<~RUBY)
      #{SERVER}
      WebMock.after_request { |_, response| print response.headers }
      Sync do
        client = Async::HTTP::Internet.new
        client.get(URL, { 'X-Id' => 'body', 'X-Trailer' => 'X-End: yes' }).read
        client.head(URL, { 'X-Id' => 'body', 'X-Head' => 'X-One: 1' }).read
        client.close
      end
    RUBY

    assert_equal '{"Connection" => "close", "X-End" => "yes"}' \
                 '{"Connection" => "close", "X-One" => "1", "Content-Length" => "4"}', out
  end

  # A cassette of WebMock 6.0.0 has text as text.
  def test_the_encoding_of_what_patron_streams
    out = run_with('patron', <<~RUBY)
      #{SERVER}
      WebMock.after_request { |_, response| print response.body, response.body.encoding }
      Patron::Session.new.stream(:get, URL, { 'X-Id' => 'text' }, &:read)
    RUBY

    assert_equal 'textUTF-8', out
  end

  # A client that finds no length of its own says that it sends chunks; curb looks for `Content-Length`.
  def test_the_declared_length_of_an_upload_counts
    out = run_with('curb', <<~RUBY)
      WebMock.stub_request(:put, 'a.com').with(body: 'abc')
      easy = Curl::Easy.new('http://a.com')
      easy.headers['content-length'] = '3'
      easy.http_put(StringIO.new('abcdef'))
      print easy.response_code, easy.headers['Transfer-Encoding']
    RUBY

    assert_equal '200chunked', out
  end

  private

  def run_with(client, code)
    out, status = Bundler.with_unbundled_env do
      Open3.capture2e({ 'GEM_HOME' => ORACLE_GEMS, 'GEM_PATH' => ORACLE_GEMS }, RbConfig.ruby, '-W0', "-I#{LIB}/compat",
                      "-I#{LIB}", '-rsocket', '-rtempfile', '-e', <<~RUBY)
                        begin; require '#{client}'; rescue LoadError; print 'skip'; exit; end
                        require 'webmock'
                        WebMock.enable!
                        #{code}
                      RUBY
    end
    if out == 'skip'
      flunk "#{client} is not installed in #{ORACLE_GEMS}" if ENV['FAST_RSPEC_REQUIRE_CLIENTS'] == '1'
      skip "#{client} is not installed"
    end

    assert_predicate status, :success?, out
    out
  end
end
