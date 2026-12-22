# frozen_string_literal: true

require_relative 'support'

class WebMockMatchingTest < Minitest::Test
  include WebMockTestSupport

  JSON_TYPE = { 'Content-Type' => 'application/json' }.freeze

  def test_headers_may_be_declared_in_part
    with_webmock do
      stub_request(:get, 'a.com').with(headers: hash_including('X-Id' => /\d/)).to_return(body: 'including')
      stub_request(:get, 'b.com').with(headers: hash_excluding('X-Id')).to_return(body: 'excluding')

      assert_equal %w[including excluding], [get('http://a.com/', 'x-id' => '1').body, get('http://b.com/').body]
      assert_blocked { get('http://b.com/', 'x-id' => '1') }
    end
  end

  # A symbol is a name to be written out, a string is the name.
  def test_a_string_with_an_underscore_is_another_header
    with_webmock do
      stub_request(:get, 'a.com').with(headers: { x_id: '1' })

      assert_equal '200', get('http://a.com/', 'X-Id' => '1').code
      assert_blocked { get('http://a.com/', 'X_Id' => '1') }
    end
  end

  def test_a_hash_matches_a_json_body_only_when_it_is_sent_as_one
    with_webmock do
      stub_request(:post, 'a.com').with(body: { a: '1' })
      post = ->(body, type) { Net::HTTP.post(URI('http://a.com/'), body, 'Content-Type' => type).code }

      assert_equal '200', post['a=1', 'application/x-www-form-urlencoded']
      assert_equal '200', post['{"a":"1"}', 'application/json']
      assert_blocked { post['{"a":"1"}', 'text/plain'] }
    end
  end

  # rspec-mocks' matchers hold what they expect, with symbol keys where JSON has strings.
  def test_rspec_mocks_matchers_take_symbol_keys_too
    require 'fast_rspec/rspec/mocks'
    including, excluding = RSpec::Mocks::ArgumentMatchers.then { |m| [m::ArrayIncludingMatcher, m::ArrayExcludingMatcher] }
    request = WebMock::RequestSignature.new(:post, 'a.com', body: '{"items":[{"id":2}]}', headers: JSON_TYPE)
    { including.new([{ id: 2 }]) => true, excluding.new([{ id: 2 }]) => false,
      excluding.new([{ id: 3 }]) => true }.each do |items, matches|
      pattern = WebMock::RequestPattern.new(:post, 'a.com', body: { items: items })

      assert_equal matches, pattern.matches?(request)
    end
  end

  def test_what_is_disallowed_stays_blocked_while_the_rest_may_go_out
    with_webmock do
      WebMock.allow_net_connect!(disallow: 'pay.example')

      assert_equal([false, true], %w[http://pay.example/ http://a.com/].map { |url| WebMock.net_connect_allowed?(url) })
      assert_includes assert_blocked { get('http://pay.example/') }.message,
                      'Real HTTP connections to this destination are disabled.'
    end
  end

  def test_a_block_limits_what_may_go_out_to_itself
    with_webmock do
      inside = WebMock.allow_net_connect! { WebMock.net_connect_allowed? }

      assert_equal [true, false], [inside, WebMock.net_connect_allowed?]
    end
  end

  def test_executed_requests_lists_them_in_order
    with_webmock do
      stub_request(:any, /a\.com/)
      get('http://a.com/1')
      Net::HTTP.post(URI('http://a.com/2'), 'text')
      get('http://a.com/1')

      assert_equal([[:get, '/1', nil], [:post, '/2', 'text'], [:get, '/1', nil]],
                   executed_requests.map { |request| [request.method, request.uri.path, request.body] })
    end
  end

  def test_upload_body_uses_declared_length_when_transfer_encoding_is_identity
    require 'webmock/util/upload_body'
    stream = StringIO.new('abcdef')

    headers = { 'Content-Length' => '3', 'Transfer-Encoding' => 'identity' }

    assert_equal 'abc', WebMock::Util::UploadBody.sent(stream, headers)
    assert_equal 'abcdef', stream.read
  end

  def test_multipart_forms_and_streams_are_recorded_as_sent
    with_webmock do
      stub_request(:post, 'a.com')
      form = Net::HTTP::Post.new('/')
      form.set_form([%w[name value]], 'multipart/form-data', boundary: 'b')
      stream = Net::HTTP::Post.new('/', 'Transfer-Encoding' => 'chunked')
      stream.body_stream = StringIO.new('streamed')
      Net::HTTP.start('a.com') { |http| [form, stream].each { |request| http.request(request) } }

      assert_requested(:post, 'http://a.com/', body: /name="name"\r\n\r\nvalue\r\n--b--/)
      assert_requested(:post, 'http://a.com/', body: 'streamed')
    end
  end

  # Net::HTTP raises for it, and so does a stubbed request.
  def test_a_body_given_twice_is_an_error
    with_webmock do
      stub_request(:post, 'a.com')
      request = Net::HTTP::Post.new('/').tap { |post| post.body = 'one' }

      assert_raises(ArgumentError) { Net::HTTP.start('a.com') { |http| http.request(request, 'two') } }
    end
  end

  def test_json_comparison_counts_false_and_null_as_array_element_changes
    require 'webmock/json_body_hint'
    comparison = WebMock::JsonComparison.new

    assert_equal [], comparison.paired_indexes([{ 'x' => false }], [{ 'x' => nil }])
  end

  def test_text_diff_limits_very_large_single_lines
    require 'webmock/text_body_diff'
    expected = "#{'a' * 100_000}\n"
    actual = "#{'b' * 100_000}\n"

    assert_nil WebMock::TextBodyDiff.new(expected, actual, 'text/plain').to_s
  end

  def test_text_diff_accepts_binary_utf8_and_transcodes_utf16
    require 'webmock/text_body_diff'
    binary = WebMock::TextBodyDiff.new("é\n", "ø\n".b, 'text/plain').to_s
    utf16 = WebMock::TextBodyDiff.new("one\n", "two\n".encode('UTF-16LE'), 'text/plain').to_s

    assert_includes binary, '+ø'
    assert_includes utf16, '+two'
  end

  def test_a_failure_shows_the_fields_that_differ
    with_webmock do
      stub_request(:post, 'a.com').with(body: { total: 10, items: %w[a b] })
      error = assert_blocked { Net::HTTP.post(URI('http://a.com/'), '{"total":11,"items":["a","b"],"x":null}', JSON_TYPE) }

      assert_includes error.message, "Body diff:\n  x: unexpected field with value null\n  total: expected 10, got 11\n"
    end
  end

  def test_a_failure_tells_of_a_slash_at_the_end
    with_webmock do
      stub_request(:get, 'a.com/users')

      assert_includes assert_blocked { get('http://a.com/users/') }.message, 'ends with a slash'
    end
  end

  # It names the version of Ruby or of the client.
  def test_a_suggested_stub_leaves_the_user_agent_out
    with_webmock do
      suggestion = assert_blocked { get('http://a.com/') }.message[/You can stub.*/m]

      assert_includes suggestion, "'Accept'=>'*/*'"
      refute_includes suggestion, 'User-Agent'
    end
  end
end
