# frozen_string_literal: true

require_relative 'support'
require 'zlib'

class WebMockResponsesTest < Minitest::Test
  include WebMockTestSupport

  def test_body_chunks_arrive_one_by_one
    with_webmock do
      stub_request(:get, 'a.com').to_return(body_chunks: %w[ab cd])
      chunks = []
      Net::HTTP.start('a.com') { |http| http.request_get('/') { |r| r.read_body { |chunk| chunks << chunk } } }

      assert_equal %w[ab cd], chunks
      assert_equal 'abcd', get('http://a.com/').body
      assert_raises(ArgumentError) { stub_request(:get, 'a.com').to_return(body: 'a', body_chunks: ['a']) }
    end
  end

  # As from a server that says `Content-Length: 0`, and as WebMock 6.0.0.
  def test_an_empty_body_comes_as_an_empty_string
    with_webmock do
      stub_request(:get, 'a.com')
      stub_request(:get, 'b.com').to_return(body_chunks: ['a', '', 'b'])
      stub_request(:get, 'c.com').to_return(body_chunks: [])
      read = %w[a.com b.com c.com].map do |host|
        [].tap { |parts| Net::HTTP.start(host) { |http| http.request_get('/') { |r| r.read_body { |part| parts << part } } } }
      end

      assert_equal [[''], ['a', '', 'b'], []], read
    end
  end

  # Net::HTTP tells it from the request, whether there is a body or not.
  def test_whether_a_response_is_to_be_unpacked
    with_webmock do
      stub_request(:any, 'a.com').to_return(status: 204)

      assert get('http://a.com/').decode_content
      refute get('http://a.com/', 'Accept-Encoding' => 'gzip').decode_content
      refute Net::HTTP.new('a.com').head('/').decode_content
    end
  end

  # As WebMock 6.0.0, which gives the client a `body` in the same place.
  def test_chunks_stay_away_where_a_server_sends_no_body
    with_webmock do
      stub_request(:any, 'a.com').to_return(body_chunks: %w[ab cd])
      stub_request(:any, 'b.com').to_return(body_chunks: %w[ab cd], status: 304)
      stub_request(:head, 'c.com').to_return(body: 'ab')
      bodies = %w[a.com b.com c.com].map { |host| Net::HTTP.start(host) { |http| http.head('/').body.to_s } }

      assert_equal(['', '', 'ab'], bodies)
      assert_equal(['abcd', ''], %w[a.com b.com].map { |host| get("http://#{host}/").body.to_s })
    end
  end

  # As a double that gives the chunks which it is told to, and is not made to be called without a block.
  def test_a_response_whose_read_body_the_test_has_replaced
    read = []
    with_webmock do
      stub_request(:get, 'http://a.com/').to_return(body: 'xx')
      Net::HTTP.start('a.com') do |http|
        http.request_get('/') do |response|
          response.define_singleton_method(:read_body) { |&block| block.call('x') }
          response.read_body { |chunk| read << chunk }
        end
      end
    end

    assert_equal %w[x], read
  end

  # WebMock takes a list for a body, though only curb makes something of it.
  def test_net_http_leaves_a_list_as_it_is
    with_webmock do
      stub_request(:get, 'a.com').to_return({ body: [] }, { body: %w[ab cd] })
      read = []

      assert_equal [], get('http://a.com/').body
      assert_equal %w[ab cd], get('http://a.com/').body
      Net::HTTP.start('a.com') { |http| http.request_get('/') { |response| response.read_body { |body| read << body } } }

      assert_equal [%w[ab cd]], read
    end
  end

  # Some clients tell files from text by it.
  def test_net_http_leaves_a_stubbed_body_its_encoding
    with_webmock do
      [String.new('ascii', encoding: 'BINARY'), 'ascii', "\xFF".b, ''.b, 'é'.encode('ISO-8859-1')].each do |body|
        stub_request(:get, 'a.com').to_return(body: body)

        assert_equal [body, body.encoding], [get('http://a.com/').body, get('http://a.com/').body.encoding]
      end
    end
  end

  def test_a_body_that_net_http_hands_out_may_be_changed
    with_webmock do
      stub_request(:get, 'a.com').to_return(body: 'x' * 1000)
      get('http://a.com/').body << 'y'

      assert_equal 'x' * 1000, get('http://a.com/').body
    end
  end

  # Net::HTTP asks for it by itself, and unpacks it by itself.
  def test_net_http_unpacks_a_stubbed_gzip_body
    body = Zlib.gzip('plain') # once: it contains the time
    with_webmock do
      stub_request(:get, 'a.com').to_return(body: body, headers: { 'Content-Encoding' => 'gzip' })

      response = get('http://a.com/')

      assert_equal ['plain', nil], [response.body, response['Content-Encoding']]
      assert_equal body, get('http://a.com/', 'Accept-Encoding' => 'gzip').body
    end
  end

  def test_cookies_keep_their_order
    with_webmock do
      stub_request(:get, 'a.com').to_return(headers: { 'Set-Cookie' => ['z=1; path=/', 'a=2'] })

      assert_equal ['z=1; path=/', 'a=2'], get('http://a.com/').get_fields('Set-Cookie')
    end
  end

  def test_a_raw_response_may_be_of_a_version_without_a_minor_one
    with_webmock do
      stub_request(:get, 'a.com').to_return("HTTP/2 404 \r\nx-id: 1\r\n\r\ngone")
      response = get('http://a.com/')

      assert_equal %w[404 1 gone], [response.code, response['X-Id'], response.body]
    end
  end

  def test_a_declaration_without_a_response_is_refused
    stub = WebMock::RequestStub.new(:get, 'a.com')

    [-> { stub.to_return }, -> { stub.to_raise }, -> { stub.to_return({ body: 'a' }) { {} } },
     -> { stub.to_raise(:timeout) }].each { |declaration| assert_raises(ArgumentError, &declaration) }
  end
end
