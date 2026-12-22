# frozen_string_literal: true

require 'test_helper'
require 'open3'
require 'rbconfig'

# Suites use parts of the stdlib that they never require, because the upstream gems do.
class StdlibTest < Minitest::Test
  parallelize_me! # each test runs its code in a process of its own

  LIB = File.expand_path('../../lib', __dir__)
  RAKE = Gem.loaded_specs.fetch('rake').full_require_paths.first

  # From upstream's own requires, seen in a bundle with nothing else in it.
  USES = {
    'rspec/core' => ["CGI.escape('')", "CGI.escapeHTML('')", 'ERB', 'OptionParser', 'OptParse', 'StringIO',
                     'StringScanner', "Shellwords.split('')", "''.shellescape", "''.shellsplit", '[].shelljoin'],
    'rspec/core/rake_task' => ["Shellwords.split('')", "''.shellescape", '[].shelljoin'],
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
      out, status = ruby("require #{path.inspect}; #{uses.join('; ')}; $stdout.flush; exit!(true)")

      assert_predicate status, :success?, out
    end
  end

  # Ruby warns about an autoload that leads back to a file that is being loaded.
  def test_requiring_it_by_hand_is_as_quiet_as_without_us
    files = %w[cgi/escape erb optparse shellwords stringio strscan].map { |file| "require '#{file}'" }.join('; ')
    alone, = ruby(files, '-w')

    %w[rspec/core minitest/autorun simplecov vcr].each do |path|
      assert_equal alone, ruby("require '#{path}'; #{files}; $stdout.flush; exit!(true)", '-w').first, path
    end
  end

  # erb/escape is an extension that opens the class, and so asks for the autoload in the middle of
  # its own `require`. erubi loads it alone.
  def test_erb_is_whole_whichever_of_its_files_comes_first
    use = 'p ERB.new("<%= 1 %>").result, Class.new(ERB).new("2").result, ERB::Util.h("<"), ERB::Compiler, ERB.version'
    whole, = ruby("require 'erb'; #{use}", '-w')

    %w[erb/escape erb/util erb/version erb].each do |file|
      first = "begin; require '#{file}'; rescue LoadError; nil; end" # only CRuby has erb/escape

      assert_equal whole, ruby("require 'rspec/core'; #{first}; #{use}", '-w').first, file
    end
  end

  private

  def ruby(code, *options)
    Open3.capture2e({ 'RUBYOPT' => nil, 'RUBYLIB' => nil },
                    RbConfig.ruby, *options, "-I#{LIB}/compat", "-I#{LIB}", "-I#{RAKE}", '-e', code)
  end
end
