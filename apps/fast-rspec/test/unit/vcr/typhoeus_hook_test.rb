# frozen_string_literal: true

require 'open3'
require 'rbconfig'

# Typhoeus is not in our bundle: this runs where the VCR oracle installed it. CI sets
# FAST_RSPEC_REQUIRE_TYPHOEUS=1 there, so a missing Typhoeus fails rather than skips.
class VCRTyphoeusHookTest < Minitest::Test
  LIB = File.expand_path('../../../lib', __dir__)
  ORACLE_GEMS = File.expand_path("../../../../../tmp/bundle/oracle-vcr/lib/#{RUBY_ENGINE}/" \
                                 "#{RbConfig::CONFIG['ruby_version']}", __dir__)

  # `a.invalid` never resolves: only the cassette can answer.
  def test_replays_a_recompressed_response
    out = run_typhoeus(<<~RUBY)
      require 'tmpdir'
      require 'yaml'
      Dir.mktmpdir do |dir|
        VCR.configure { |c| c.cassette_library_dir = dir }
        request = VCR::Request.new(:get, 'http://a.invalid/page', nil, {})
        response = VCR::Response.new(VCR::ResponseStatus.new(200, 'OK'), {}, 'hi', '1.1', 'vcr_decompressed' => 'gzip')
        recorded = VCR::HTTPInteraction.new(request, response).to_hash
        File.write(File.join(dir, 'page.yml'), { 'http_interactions' => [recorded] }.to_yaml)
        VCR.use_cassette('page', record: :none, recompress_response: true) do
          reply = Typhoeus.get('http://a.invalid/page')
          print [reply.code, reply.headers['Content-Encoding'], Zlib.gunzip(reply.body)]
        end
      end
    RUBY

    assert_equal '[200, "gzip", "hi"]', out
  end

  # As over HTTP/2. VCR 6.4.1 gives the same.
  def test_replays_a_response_without_a_reason
    out = run_typhoeus(<<~RUBY)
      cassette = VCR.insert_cassette('none', record: :none, match_requests_on: [:uri])
      [200, 404, 0].each_with_index do |code, i|
        response = VCR::Response.new(VCR::ResponseStatus.new(code, nil), { 'A' => ['b'] }, '', '2')
        interaction = VCR::HTTPInteraction.new(VCR::Request.new(:get, "http://a.invalid/\#{i}", nil, {}), response)
        cassette.http_interactions.interactions << interaction
      end
      print 3.times.map { |i| Typhoeus.get("http://a.invalid/\#{i}").then { |r| [r.status_message, r.response_headers.lines.first] } }
    RUBY

    assert_equal '[["OK", "HTTP/2 200 OK\r\n"], ["Mock Reason Phrase", "HTTP/2 404 Mock Reason Phrase\r\n"], ' \
                 '[nil, "HTTP/2 0 \r\n"]]', out
  end

  private

  def run_typhoeus(code)
    out, status = Bundler.with_unbundled_env do
      Open3.capture2e({ 'GEM_HOME' => ORACLE_GEMS, 'GEM_PATH' => ORACLE_GEMS }, RbConfig.ruby, '-W0', "-I#{LIB}/compat",
                      "-I#{LIB}", '-e', "begin; require 'typhoeus'; rescue LoadError; print 'skip'; exit; end\n" \
                                        "require 'vcr'; VCR.configure { |c| c.hook_into :typhoeus }\n#{code}")
    end
    if out == 'skip'
      flunk "typhoeus is not installed in #{ORACLE_GEMS}" if ENV['FAST_RSPEC_REQUIRE_TYPHOEUS'] == '1'
      skip 'typhoeus is not installed'
    end

    assert_predicate status, :success?, out
    out
  end
end
