# frozen_string_literal: true

require 'open3'
require 'rbconfig'

# Typhoeus is not in our bundle: this runs where the oracles installed it.
class VCRTyphoeusHookTest < Minitest::Test
  LIB = File.expand_path('../../../lib', __dir__)
  ORACLE_GEMS = File.expand_path("../../../../../tmp/bundle/oracles/vcr/lib/ruby/#{RbConfig::CONFIG['ruby_version']}",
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
      Open3.capture2e({ 'GEM_PATH' => ORACLE_GEMS }, RbConfig.ruby, '-W0', "-I#{LIB}/compat",
                      "-I#{LIB}", '-e', "begin; require 'typhoeus'; rescue LoadError; print 'skip'; exit; end\n" \
                                        "require 'vcr'; VCR.configure { |c| c.hook_into :typhoeus }\n#{code}")
    end
    skip 'typhoeus is not installed' if out == 'skip'

    assert_predicate status, :success?, out
    out
  end
end
