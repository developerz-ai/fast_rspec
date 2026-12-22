# frozen_string_literal: true

require_relative 'support'

class VCRCassetteTest < Minitest::Test
  include VCRTestSupport

  # As written by upstream 6.4.0.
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
    recorded_with: VCR 6.4.0
  YAML

  def test_reads_and_writes_upstreams_format
    with_vcr do |dir|
      File.write("#{dir}/x.yml", UPSTREAM)
      cassette = VCR::Cassette.new('x')

      assert_equal UPSTREAM, VCR.cassette_serializers[:yaml].serialize(cassette.serializable_hash)
      assert_equal 'hé', cassette.http_interactions.interactions.first.response.body
    end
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

  def plays(url, times, **)
    VCR.use_cassette('x', **) do
      Array.new(times) { !VCR.http_interactions.response_for(VCR::Request.new(:get, url)).nil? }
    end
  end
end
