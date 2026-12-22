# frozen_string_literal: true

require 'open3'
require 'rbconfig'

# Typhoeus is not in our bundle: this runs where the VCR oracle installed it. CI sets
# FAST_RSPEC_REQUIRE_TYPHOEUS=1 there, so a missing Typhoeus fails rather than skips.
class VCRTyphoeusHookTest < Minitest::Test
  LIB = File.expand_path('../../../lib', __dir__)
  ORACLE_GEMS = File.expand_path("../../../../../tmp/bundle/oracle-vcr/lib/ruby/#{RbConfig::CONFIG['ruby_version']}",
                                 __dir__)

  def test_replays_a_recompressed_response
    out = run_typhoeus(<<~RUBY)
      response = VCR::Response.new(VCR::ResponseStatus.new(200, 'OK'), {}, 'hi', '1.1', 'vcr_decompressed' => 'gzip')
      response.recompress
      handler = VCR::LibraryHooks::Typhoeus::RequestHandler.allocate
      handler.define_singleton_method(:stubbed_response) { response }
      print handler.send(:stubbed_headers, '')[:headers]['Content-Encoding']
    RUBY

    assert_equal 'gzip', out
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
