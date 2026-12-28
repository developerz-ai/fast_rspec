# frozen_string_literal: true

require 'test_helper'
require_relative 'support/ruby_command'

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
    'simplecov' => %w[CGI.escape('') Date DateTime Digest::SHA1 Dir.mktmpdir{} Etc Forwardable JSON Open3 Ripper
                      SecureRandom SimpleDelegator Tempfile Time.parse('0:00') YAML 1.to_json 1.to_yaml],
    'webmock' => %w[Date DateTime Digest::SHA1 JSON Net::HTTP PP Resolv SecureRandom StringScanner Time.parse('0:00')
                    URI YAML 1.pretty_inspect 1.to_json 1.to_yaml],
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
    files = %w[cgi/escape erb open3 optparse pp shellwords stringio strscan tmpdir yaml]
            .map { |file| "require '#{file}'" }.join('; ')
    alone, = ruby(files, '-w')

    %w[rspec/core simplecov webmock vcr].each do |path|
      assert_equal alone, ruby("require '#{path}'; #{files}", '-w').first, path
    end
    autorun = "require 'minitest/autorun'; #{files}; $stdout.flush; exit!(true)" # before it runs a suite

    assert_equal alone, ruby(autorun, '-w', own_process: true).first
  end

  def test_late_methods_take_what_the_librarys_own_do
    use = <<~RUBY
      p({ 'a' => [1] }.to_yaml(indentation: 4), { 'a' => 1 }.to_yaml({ header: true }), [1].pretty_inspect)
      p 1.method(:to_yaml).owner, 1.method(:pretty_inspect).owner
    RUBY

    assert_equal ruby("require 'yaml'; require 'pp'; #{use}").first, ruby("require 'webmock'; #{use}").first
  end

  # rspec-core's suite has a spec for that: the ancestors of an example group tell where things come from.
  def test_nothing_anonymous_among_the_ancestors
    out, = ruby('%w[simplecov webmock rspec/core].each { |path| require path }; puts String.ancestors, Array.ancestors')

    assert_includes out, 'LateMethods yaml'
    refute_match(/#<(Module|Class):/, out)
  end

  # erb/escape is an extension that opens the class, and so asks for the autoload in the middle of
  # its own `require`. erubi loads it alone.
  def test_erb_is_whole_whichever_of_its_files_comes_first
    uses = ['ERB.version', 'ERB.new("<%= 1 %>").result', 'Class.new(ERB).new("2").result', 'ERB::Util.h("<")', 'ERB::Compiler']
    whole = ruby("require 'erb'; p(#{uses.join(', ')})", '-w').first.lines

    # Whatever is asked for first has to do with what that file has loaded.
    %w[erb/escape erb/util erb/version erb].each_with_index do |file, index|
      first = "begin; require '#{file}'; rescue LoadError; nil; end" # only CRuby has erb/escape
      out, = ruby("require 'rspec/core'; #{first}; p(#{uses.rotate(index).join(', ')}); require 'erb'", '-w')

      assert_equal whole.rotate(index), out.lines, file
    end
  end

  private

  def ruby(code, *options, **)
    out, err, status = RubyCommand.capture({ 'RUBYOPT' => nil, 'RUBYLIB' => nil },
                                           *options, "-I#{LIB}/compat", "-I#{LIB}", "-I#{RAKE}", '-e', code, **)
    [out + err, status]
  end
end
