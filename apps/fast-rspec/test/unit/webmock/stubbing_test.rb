# frozen_string_literal: true

require_relative 'support'

class WebMockStubbingTest < Minitest::Test
  include WebMockTestSupport

  def test_the_latest_matching_stub_answers
    with_webmock do
      stub_request(:any, 'www.example.com').to_return(body: 'old')
      stub_request(:get, /example/).to_return(body: 'new', status: [418, 'Teapot'], headers: { x_id: 1 })
      response = get('http://www.example.com')

      assert_equal %w[new 418 Teapot 1], [response.body, response.code, response.message, response['X-Id']]
    end
  end

  def test_responses_come_in_sequence_and_the_last_repeats
    with_webmock do
      stub_request(:get, 'a.com').to_return({ body: '1' }, { body: '2' }).times(2).then.to_return(body: '3')

      assert_equal %w[1 2 1 2 3 3], Array.new(6) { get('http://a.com').body }
    end
  end

  def test_equivalent_spellings_of_a_uri_are_one
    with_webmock do
      stub_request(:get, 'http://Example.com:80/a%62/../c d?b=2&a[]=1').to_return(body: 'ok')

      assert_equal 'ok', get('http://example.com/c%20d?a%5B%5D=1&b=2').body
      assert_blocked { get('http://example.com/c%20d?a%5B%5D=1&b=3') }
    end
  end

  def test_a_template_without_a_port_means_the_default_one
    with_webmock do
      stub_request(:get, Addressable::Template.new('http://a.com/search{?q}'))

      assert_equal '200', get('http://a.com:80/search?q=a%3Ab').code
      assert_blocked { get('http://a.com:8080/search?q=1') }
    end
  end

  def test_a_partial_query_that_expects_nothing_matches_a_uri_without_query
    with_webmock do
      { hash_including({}) => 'including', hash_excluding({}) => 'excluding' }.each do |query, body|
        stub_request(:get, 'http://a.com/').with(query: query).to_return(body: body)

        assert_equal [body, body], [get('http://a.com/').body, get('http://a.com/?b=1').body]
      end
    end
  end

  def test_json_bodies_match_whatever_their_format
    with_webmock do
      stub_request(:post, 'a.com').with(body: { a: [1, { b: nil }], c: hash_including(d: /x/) })
      headers = { 'Content-Type' => 'application/json' }
      post = ->(body) { Net::HTTP.post(URI('http://a.com'), body, headers).code }

      assert_equal '200', post['{"c": {"d": "xyz", "e": 1}, "a": [1, {"b": null}]}']
      assert_blocked { post['{"c": {"d": "abc"}, "a": [1, {"b": null}]}'] }
    end
  end

  def test_errors_name_the_request_and_suggest_a_stub
    with_webmock do
      stub_request(:post, 'a.com').with(body: '{"a":1,"b":2}')
      suggestion = 'stub_request(:post, "http://a.com/").'
      error = assert_blocked do
        Net::HTTP.post(URI('http://a.com'), '{"b":2,"a":1}', 'Content-Type' => 'application/json')
      end

      ['Unregistered request: POST http://a.com/ with body \'{"b":2,"a":1}\'', suggestion,
       WebMock::JsonBodyHint::STUB_HINT].each { |text| assert_includes error.message, text }
    end
  end

  # It may count, or have changed its mind.
  def test_a_lambda_for_the_uri_is_not_asked_again_for_a_diff_of_the_bodies
    with_webmock do
      asked = 0
      any_uri = ->(_uri) { (asked += 1) == 1 || raise('asked again') }
      stub_request(:post, any_uri).with(body: "a\nb")
      error = assert_blocked { Net::HTTP.post(URI('http://a.com'), "a\nc", 'Content-Type' => 'text/plain') }

      assert_equal 1, asked
      refute_includes error.message, 'Body diff'
    end
  end

  # As WebMock 6.0.0 does, whose hints about JSON ask it again, too.
  def test_a_lambda_that_raises_when_asked_again_leaves_the_message_alone
    with_webmock do
      asked = 0
      any_uri = ->(_uri) { (asked += 1) == 1 || raise('asked again') }
      stub_request(:post, any_uri).with(body: '{"a":1,"b":2}')
      error = assert_blocked { Net::HTTP.post(URI('http://a.com'), '{"b":2,"a":1}', 'Content-Type' => 'application/json') }

      assert_equal 2, asked
      assert_includes error.message, 'Unregistered request: POST http://a.com/'
    end
  end

  # Nor does WebMock 6.0.0 catch what is no StandardError there.
  def test_a_lambda_that_wants_to_end_the_process_when_asked_again_may
    with_webmock do
      asked = 0
      any_uri = ->(_uri) { (asked += 1) == 1 || raise(Interrupt, 'asked again') }
      stub_request(:post, any_uri).with(body: { a: 1 })

      assert_raises(Interrupt) { Net::HTTP.post(URI('http://a.com'), '{a: 1}', 'Content-Type' => 'application/json') }
    end
  end

  # As a lambda for the URI: WebMock 6.0.0 leaves the diff out as well.
  def test_a_matcher_in_the_query_is_not_asked_again_for_a_diff_of_the_bodies
    with_webmock do
      asked = 0
      matcher = ->(_value) { asked += 1 }
      stub_request(:post, 'a.com').with(query: hash_including(id: matcher), body: { a: 1 })
      error = assert_blocked { Net::HTTP.post(URI('http://a.com/?id=5'), '{"a":2}', 'Content-Type' => 'application/json') }

      assert_equal 1, asked
      refute_includes error.message, 'Body diff'
    end
  end

  def test_timeouts_and_exceptions
    with_webmock do
      stub_request(:get, 'a.com').to_timeout.then.to_raise(IOError)

      assert_equal([Net::OpenTimeout, IOError], Array.new(2) do
        get('http://a.com')
      rescue StandardError => e
        e.class
      end)
    end
  end

  def test_requests_are_counted_per_pattern
    with_webmock do
      stub = stub_request(:get, /a\.com/)
      2.times { get('http://a.com/x', 'K' => 'v') }

      assert_requested(stub, times: 2)
      assert_requested(:get, 'http://a.com/x', headers: { k: 'v' }, at_least_times: 2)
      assert_not_requested(:get, 'http://a.com/y')
    end
  end

  def test_the_allow_list_decides_what_may_go_out
    with_webmock do
      WebMock.disable_net_connect!(allow_localhost: true, allow: ['x.com:8080', %r{y\.com/ok}, 'https://z.com/a'])
      allowed = ->(url) { WebMock.net_connect_allowed?(url) }

      assert_equal [true, true, false, true, false, true, false],
                   ['http://localhost:9', 'http://x.com:8080/q', 'http://x.com', 'http://y.com/ok/1', 'http://y.com',
                    'https://z.com/a', 'https://z.com/b'].map(&allowed)
    end
  end

  def test_a_stubbed_streamed_body_can_still_be_read_in_chunks
    with_webmock do
      stub_request(:get, 'a.com').to_return(body: 'chunks')
      read = +''
      Net::HTTP.start('a.com') { |http| http.request_get('/') { |r| r.read_body { |chunk| read << chunk } } }

      assert_equal 'chunks', read
    end
  end

  def test_a_changed_uri_forgets_what_was_worked_out_for_the_old_one
    uri = WebMock::Util::URI.normalize_uri('http://a.com/b?c=1')
    same = WebMock::Util::URI.normalize_uri('http://a.com/b?c=1')
    uri.path = '/other'

    assert_equal 2, [uri, same].uniq.size
    assert_equal 'http://a.com:80/b?c=1', WebMock::Util::URI.normalize_uri('http://a.com/b?c=1').to_s
  end

  def test_a_uri_changed_in_place_leaves_the_next_lookup_alone
    WebMock::Util::URI.normalize_uri('http://a.com/in-place').path.replace('/other')

    assert_equal '/in-place', WebMock::Util::URI.normalize_uri('http://a.com/in-place').path
  end
end
