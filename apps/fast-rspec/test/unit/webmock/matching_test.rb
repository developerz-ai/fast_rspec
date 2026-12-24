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

  # `=1` has a parameter, with an empty name. WebMock 6.0.0 raises a NoMethodError for it.
  def test_a_parameter_without_a_name
    with_webmock do
      stub_request(:get, 'http://a.com/?=1').to_return(body: 'nameless')
      stub_request(:get, 'http://a.com/').with(query: { a: 1 }).to_return(body: 'named')
      stub_request(:get, 'http://a.com/').with(query: { '' => 2, 'a' => 1 }).to_return(body: 'both')

      assert_equal(%w[nameless named both], %w[?=1 ?a=1 ?a=1&=2].map { |query| get("http://a.com/#{query}").body })
      assert_equal({ 'a' => ['1'], '' => '' }, WebMock::Util::QueryMapper.query_to_values('a[]=1&='))
    end
  end

  # `a=1` has no `a[b]`. WebMock 6.0.0 raises an IndexError.
  def test_a_parameter_within_one_that_has_a_value
    with_webmock do
      stub_request(:any, 'http://a.com/?a=1')
      stub_request(:post, 'http://b.com/').with(body: { a: '1' })

      assert_blocked { get('http://a.com/?a=1&a[b]=2') }
      assert_blocked { Net::HTTP.post_form(URI('http://b.com/'), 'a' => '1', 'a[b]' => '2') }
      stub_request(:get, 'http://a.com/?a=1&a[b]=2').to_return(body: 'both')

      assert_equal('both', get('http://a.com/?a[b]=2&a=1&a[b]=2').body)
    end
  end

  # Upstream finds the name of the list in the value, and its specs expect that.
  def test_a_list_within_a_value_that_contains_its_name
    with_webmock do
      assert_equal({ 'x' => '5' }, WebMock::Util::QueryMapper.query_to_values('x=5&x[5][]=1'))
      assert_equal({ 'x' => '5', 'x[6][]' => '1' }, WebMock::Util::QueryMapper.query_to_values('x=5&x[6][]=1'))
    end
  end

  # As WebMock 6.0.0, and as clients send a user without a password.
  def test_basic_auth_with_a_user_alone
    with_webmock do
      stub_request(:get, 'a.com').with(basic_auth: %w[api-key])

      assert_equal '200', get('http://a.com/', 'Authorization' => "Basic #{['api-key:'].pack('m0')}").code
      assert_blocked { get('http://a.com/', 'Authorization' => "Basic #{['api-key'].pack('m0')}") }
    end
  end

  def test_a_question_mark_in_a_fragment_begins_no_query
    pattern = WebMock::RequestPattern.new(:get, 'http://a.com/#/list?page=1', query: :any)
    matching = %w[/#/list?page=1 /?a=1#/list?page=1 /#/list?page=2].select do |path|
      pattern.matches?(WebMock::RequestSignature.new(:get, "http://a.com#{path}"))
    end

    assert_equal(%w[/#/list?page=1 /?a=1#/list?page=1], matching)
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

  # The texts of WebMock 6.0.0.
  def test_rspec_mocks_matchers_in_a_query_are_shown_as_they_are_written
    require 'fast_rspec/rspec/mocks'
    extend RSpec::Mocks::ArgumentMatchers

    { { q: hash_including('r' => '1') } => '{"q" => hash_including("r" => "1")}',
      { q: [hash_excluding(r: 1)] } => '{"q" => [hash_not_including("r" => "1")]}',
      hash_including(q: hash_including(r: hash_including(s: /x/))) =>
        'hash_including({"q" => hash_including("r" => hash_including("s" => /x/))})' }.each do |query, text|
      shown = WebMock::RequestPattern.new(:get, 'a.com', query: query).to_s

      # Ruby writes a hash with spaces since 3.4.
      assert_equal "GET http://a.com/ with query params #{text}".delete(' '), shown.delete(' ')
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

  # As in WebMock 6.0.0, which also asks again with the text if the bytes and the Regexp do not go together.
  def test_a_regexp_matches_the_text_in_bytes
    { 'é'.b => [/é/, /\xC3/n], "\xFFé" => [/é/, /\xC3/n], 'a' => [/é|a/] }.each do |body, patterns|
      request = WebMock::RequestSignature.new(:put, 'a.com', body: body)

      patterns.each { |pattern| assert_operator WebMock::RequestPattern.new(:put, 'a.com', body: pattern), :matches?, request }
      refute_operator WebMock::RequestPattern.new(:put, 'a.com', body: /ø/), :matches?, request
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

  def test_a_failure_shows_the_fields_that_differ
    with_webmock do
      stub_request(:post, 'a.com').with(body: { total: 10, items: %w[a b] })
      error = assert_blocked { Net::HTTP.post(URI('http://a.com/'), '{"total":11,"items":["a","b"],"x":null}', JSON_TYPE) }

      assert_includes error.message, "Body diff:\n  x: unexpected field with value null\n  total: expected 10, got 11\n"
    end
  end

  # What WebMock 6.0.0 answers with hashdiff 2.0.0.
  def test_lists_differ_as_they_do_to_hashdiff
    { [[1, 2, 1], [1]] => [['-', '[1]', 2], ['-', '[0]', 1]],
      [%w[a b], %w[c b d]] => [['~', '[0]', 'a', 'c'], ['+', '[2]', 'd']],
      [%w[a b], %w[b a]] => [['+', '[0]', 'b'], ['-', '[2]', 'b']],
      [[nil, false], [false, nil]] => [['~', '[0]', nil, false], ['~', '[1]', false, nil]],
      [[[1] * 9], [[1] * 8]] => [['-', '[0][0]', 1]],
      [[[1, 2]], [[1, 3]]] => [['~', '[0]', [1, 2], [1, 3]]] }.each do |(sent, declared), changes|
      assert_equal changes, diff_of(sent, declared).body_diff
    end
  end

  # As WebMock 6.0.0 has it.
  def test_a_failure_names_the_elements_of_a_list_or_shows_it
    long = { note: 'x' * 80 }

    { [[1, 2, 3], [1, 2]] => '[2]: unexpected item with value 3',
      [[3, 2, 1], [1, 2, 3]] => '(root): expected [1,2,3], got [3,2,1]',
      [[1, long, 3], [2, long, 4]] => "[0]: expected 2, got 1\n  [2]: expected 4, got 3",
      [[long, { a: [nil, false] }], [long, { a: [false, nil] }]] =>
        "[1].a[0]: expected false, got null\n  [1].a[1]: expected null, got false" }.each do |(sent, declared), text|
      assert_equal "Body diff:\n  #{text}\n", diff_of(sent, declared).formatted
    end
  end

  # On each of five levels any list could be the counterpart of any: ten billion pairs of numbers.
  def test_all_lists_of_a_body_share_one_limit
    sent, declared = [*1..200_000].each_slice(100_000).map { |values| nested_list(values) }
    compared = 0
    comparison = WebMock::JsonComparison.new
    comparison.define_singleton_method(:same?) do |*values|
      (compared += 1) > 1_000_000 ? raise('without a limit') : super(*values)
    end

    assert_equal [['~', ['a'], sent, declared]], comparison.changes({ 'a' => sent }, { 'a' => declared })
  end

  def test_what_is_alike_in_nested_lists_takes_nothing_from_the_limit
    sent, declared = Array.new(2) { nested_list([*1..100_000]) }
    declared[4][4][4][4][4] = 0
    comparison = WebMock::JsonComparison.new(max_steps: 1000)

    assert_equal [['~', [4, 4, 4, 4, 4], 44_445, 0]], comparison.changes(sent, declared)
  end

  # WebMock 6.0.0 looks into a list that is declared as one if it has 128 values at most, itself included.
  def test_a_long_list_that_is_declared_is_not_compared
    sent = [1] * 127

    assert_nil diff_of(sent, [2] * 128).formatted
    [[sent, [2] * 127], [sent, ([2] * 128).to_json], [{ a: sent }, { a: [2] * 128 }]].each do |bodies|
      assert_match(/\ABody diff:/, diff_of(*bodies).formatted)
    end
  end

  def test_a_failure_shows_the_lines_that_differ_whatever_their_encoding
    expected = "é\nsame\n"
    actual = "ø\nsame\n"
    diff = "Body diff (- expected, + actual):\n@@ -1 +1 @@\n-é\n+ø\n"

    [actual.b, actual.encode('UTF-16LE'), actual.encode('ISO-8859-1'), "ø\r\nsame"].each do |body|
      assert_equal diff, text_diff(expected, body)
    end
    [actual.encode('ISO-8859-1').b, "ø\nsame\n\u0085"].each { |body| assert_nil text_diff(expected, body) }
  end

  def test_a_failure_shows_no_diff_that_is_longer_than_the_message
    long = 'x' * 1983

    assert_includes text_diff("#{long}\nsame", "a\nsame"), long
    assert_nil text_diff("#{long}x\nsame", "a\nsame")
    assert_nil text_diff("#{"same\n" * 13_108}a", "#{"same\n" * 13_108}b")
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

  private

  def diff_of(sent, declared)
    request = WebMock::RequestSignature.new(:post, 'a.com', body: sent.to_json, headers: JSON_TYPE)
    WebMock::RequestBodyDiff.new(request, WebMock::RequestStub.new(:post, 'a.com').with(body: declared))
  end

  # Ten lists of ten lists of …
  def nested_list(values) = values.size > 10 ? nested_list(values.each_slice(10).to_a) : values

  def text_diff(expected, actual) = WebMock::TextBodyDiff.new(expected, actual, 'text/plain').to_s
end
