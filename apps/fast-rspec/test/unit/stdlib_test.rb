# frozen_string_literal: true

require 'test_helper'
require 'open3'
require 'rbconfig'

# Suites use parts of the stdlib that they never require, because the upstream gems do.
class StdlibTest < Minitest::Test
  parallelize_me! # each test runs its code in a process of its own

  LIB = File.expand_path('../../lib', __dir__)

  # From upstream's own requires, seen in a bundle with nothing else in it.
  USES = {
    'minitest/autorun' => %w[Dir.mktmpdir{} Dir.tmpdir Etc FileUtils OptionParser SimpleDelegator StringIO Tempfile],
    'simplecov' => %w[CGI.escape('') Date DateTime Digest::SHA1 Etc Forwardable JSON Time.parse('0:00') 1.to_json],
    'webmock' => %w[Date DateTime Digest::SHA1 JSON Net::HTTP Resolv SecureRandom StringScanner Time.parse('0:00')
                    URI YAML 1.to_json],
    'vcr' => %w[CGI.escape('') ERB JSON StringIO Zlib 1.to_json],
    'faker' => %w[Date DateTime Digest::SHA1 JSON OpenSSL SecureRandom Time.parse('0:00') YAML 1.to_json],
    'factory_bot' => %w[SecureRandom SimpleDelegator Singleton Timeout]
  }.freeze

  USES.each do |path, uses|
    define_method("test_what_#{path.tr('/', '_')}_brings_along") do
      # RubyGems and Bundler may have loaded some of it themselves.
      code = "require #{path.inspect}; #{uses.join('; ')}; $stdout.flush; exit!(true)"
      out, status = Open3.capture2e({ 'RUBYOPT' => nil, 'RUBYLIB' => nil },
                                    RbConfig.ruby, "-I#{LIB}/compat", "-I#{LIB}", '-e', code)

      assert_predicate status, :success?, out
    end
  end
end
