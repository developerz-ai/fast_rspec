# frozen_string_literal: true

require 'zlib'
require_relative 'support'

class VCRCassetteTest < Minitest::Test
  include VCRTestSupport

  # As written by upstream 6.4.1.
  UPSTREAM = <<~YAML
    ---
    http_interactions:
    - request:
        method: get
        uri: http://a.com/x?b=1&a=2
        body:
          encoding: US-ASCII
          string: ''
        headers:
          Accept:
          - "*/*"
      response:
        status:
          code: 200
          message: OK
        headers:
          Content-Length:
          - '2'
        body:
          encoding: UTF-8
          string: hé
      recorded_at: Mon, 21 Dec 2026 10:00:00 GMT
    recorded_with: VCR 6.4.1
  YAML

  def test_reads_and_writes_upstreams_format
    with_vcr do |dir|
      File.write("#{dir}/x.yml", UPSTREAM)
      cassette = VCR::Cassette.new('x')

      assert_equal UPSTREAM, VCR.cassette_serializers[:yaml].serialize(cassette.serializable_hash)
      assert_equal 'hé', cassette.http_interactions.interactions.first.response.body
    end
  end

  # Not for each comparison: in the opposite order each request is compared with all that are left.
  def test_a_uri_is_read_once_also_where_parameters_are_ignored
    with_vcr do
      without_key = VCR.request_matchers.uri_without_param(:key)
      VCR.configuration.register_request_matcher(:uri_without_key, &without_key)
      record('x', *(1..40).map { |number| "http://a.com/#{number}?b=1&key=#{number}" })

      [without_key, :uri_without_key].each do |matcher|
        read = count_parsed_uris
        interactions = VCR::Cassette.new('x', match_requests_on: [:method, matcher]).http_interactions
        missing = 40.downto(0).reject do |number|
          interactions.response_for(VCR::Request.new(:get, "http://a.com/#{number}?key=x&b=1"))
        end

        assert_equal [0], missing
        assert_equal 1, read['http://a.com/1?b=1&key=1']
      end
    end
  end

  # As VCR 6.4.1, which reads the cassette for the date. Without the interval, both read it for the first request.
  def test_a_damaged_cassette_shows_when_it_is_inserted
    with_vcr do |dir|
      File.write("#{dir}/x.yml", "--- {}\n")

      assert_raises(VCR::Errors::InvalidCassetteFormatError) do
        VCR::Cassette.new('x', record: :none, re_record_interval: 60)
      end
    end
  end

  # Replacing text in a compressed body would find nothing.
  def test_a_body_is_compressed_again_after_the_hooks_have_replaced_text_in_it
    with_vcr(decode_compressed_response: true, recompress_response: true) do
      VCR.configure { |config| config.filter_sensitive_data('<KEY>') { 'secret' } }
      zipped = interaction('http://a.com/1', body: Zlib.gzip('a secret'))
      zipped.response.headers = { 'Content-Encoding' => ['gzip'] }
      VCR.use_cassette('x') { VCR.record_http_interaction(zipped) }

      played = VCR::Cassette.new('x').http_interactions.interactions.first.response

      assert_equal ['a secret', 'gzip'], [Zlib.gunzip(played.body), played.headers['Content-Encoding']]
    end
  end

  # Upstream 6.4.1 inflates here once more, which raises.
  def test_a_body_with_deflate_is_compressed_again
    response = interaction('http://a.com/1', body: Zlib::Deflate.deflate('hi')).response
    response.headers = { 'Content-Encoding' => ['deflate'] }
    response.decompress
    body = response.body.dup
    response.recompress

    assert_equal %w[hi hi deflate],
                 [body, Zlib::Inflate.inflate(response.body), response.headers['Content-Encoding']]
  end

  def test_the_answer_to_head_has_nothing_to_decompress
    response = interaction('http://a.com/1', body: '').response
    response.headers = { 'Content-Encoding' => ['gzip'] }

    refute_predicate response, :compressed?
    response.decompress

    assert_equal ['', { 'Content-Encoding' => ['gzip'] }], [response.body, response.headers]
  end

  def test_metadata_is_kept_with_the_recording
    with_vcr do
      VCR.use_cassette('x') do |cassette|
        cassette.metadata['ticket'] = 7
        VCR.record_http_interaction(interaction('http://a.com/1'))
      end

      assert_equal({ 'ticket' => 7 }, VCR::Cassette.new('x').metadata)
    end
  end

  # A cassette that records starts without any, and is written without: VCR 6.4.1 does the same.
  def test_metadata_is_gone_when_something_is_added_to_the_recording
    with_vcr do
      record = lambda do |mode, url|
        VCR.use_cassette('x', record: mode) do |cassette|
          cassette.metadata.dup.tap do
            cassette.metadata['ticket'] = 7 if mode == :once
            VCR.record_http_interaction(interaction(url))
          end
        end
      end

      assert_equal [{}, {}], [record[:once, 'http://a.com/1'], record[:new_episodes, 'http://a.com/2']]
      reopened = VCR::Cassette.new('x')

      assert_equal [2, {}], [reopened.http_interactions.interactions.size, reopened.metadata]
    end
  end

  def test_filtering_leaves_frozen_and_shared_strings_alone
    url = 'http://a.com/secret'
    shared = +'secret'
    filtered = VCR::HTTPInteraction.new(VCR::Request.new(:get, url, shared, { 'X-secret' => [url] }), nil).hook_aware
    filtered.filter!('secret', '<KEY>')

    assert_equal ['http://a.com/<KEY>', '<KEY>', { 'X-<KEY>' => ['http://a.com/<KEY>'] }], filtered.request.to_a[1..3]
    assert_equal 'secret', shared
  end

  def test_each_interaction_is_played_once_unless_repeats_are_allowed
    with_vcr do
      record('x', 'http://a.com/1', 'http://a.com/1')

      assert_equal [true, true, false], plays('http://a.com/1', 3)
      assert_equal [true, true, true], plays('http://a.com/1', 3, allow_playback_repeats: true)
    end
  end

  def test_unused_interactions_do_not_hide_the_blocks_own_error
    with_vcr do
      record('x', 'http://a.com/1')
      errors = [-> { raise 'boom' }, -> {}].map do |block|
        VCR.use_cassette('x', allow_unused_http_interactions: false) { block.call }
      rescue StandardError => e
        e.class
      end

      assert_equal [RuntimeError, VCR::Errors::UnusedHTTPInteractionError], errors
    end
  end

  def test_custom_matchers_decide_on_their_own
    with_vcr do
      record('x', 'http://a.com/1')
      options = { match_requests_on: [:method, ->(real, recorded) { real.uri[-1].to_i == recorded.uri[-1].to_i + 1 }] }
      found = VCR.use_cassette('x', options) do
        [1, 2].map { |n| VCR.http_interactions.has_interaction_matching?(VCR::Request.new(:get, "http://a.com/#{n}")) }
      end

      assert_equal [false, true], found
    end
  end

  def test_uris_match_whatever_their_spelling
    with_vcr do
      record('x', 'http://A.com:80')
      matched = VCR.use_cassette('x') do
        VCR.http_interactions.has_interaction_matching?(VCR::Request.new(:get, 'http://a.com/'))
      end

      assert matched
    end
  end

  def test_filters_hide_a_secret_on_disk_only
    with_vcr do |dir|
      VCR.configuration.filter_sensitive_data('<KEY>') { 's3cret' }
      record('x', 'http://a.com/?k=s3cret')

      assert_equal ['http://a.com/?k=<KEY>'], recorded_uris(dir, 'x')
      VCR.use_cassette('x') do
        assert_equal 'http://a.com/?k=s3cret', VCR.http_interactions.interactions.first.request.uri
      end
    end
  end

  def test_a_cassette_without_new_recordings_is_not_written
    with_vcr do |dir|
      File.write("#{dir}/x.yml", UPSTREAM)
      File.chmod(0o444, "#{dir}/x.yml")
      before = File.stat("#{dir}/x.yml").ino
      VCR.use_cassette('x', record: :new_episodes) { VCR.http_interactions.interactions }

      assert_equal before, File.stat("#{dir}/x.yml").ino
    end
  end

  def test_a_name_becomes_a_safe_path
    with_vcr do |dir|
      real = File.realpath(dir)
      paths = { 'a b/c: d.yml' => 'a_b/c_d.yml', '1.2_x.json' => '1_2_x.json', 'no.dir/file' => 'no_dir/file' }

      assert_equal(paths.values.map { |path| "#{real}/#{path}" }, paths.keys.map do |name|
        VCR.cassette_persisters[:file_system].absolute_path_to_file(name)
      end)
    end
  end

  private

  # How often each was, by URI, from now on.
  def count_parsed_uris
    read = Hash.new(0)
    VCR.configuration.uri_parser = Class.new do
      define_singleton_method(:parse) { |uri| URI.parse(uri).tap { read[uri] += 1 } }
    end
    read
  end

  def plays(url, times, **)
    VCR.use_cassette('x', **) do
      Array.new(times) { !VCR.http_interactions.response_for(VCR::Request.new(:get, url)).nil? }
    end
  end
end
