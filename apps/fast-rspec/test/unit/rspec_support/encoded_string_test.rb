# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/rspec/support/encoded_string'
require_relative '../rspec_core/support/command'

# Texts that an example fails with, of which some come from another process.
class EncodedStringTest < Minitest::Test
  include RSpecCore::Command

  EncodedString = RSpec::Support::EncodedString

  # Ruby knows of the first that it is valid, and has to find out about the second.
  def ways(string) = [string.tap(&:valid_encoding?), Marshal.load(Marshal.dump(string))]

  def test_what_comes_from_another_process_reads_the_same
    text = "h\u00e9llo\n"
    %w[UTF-8 UTF-16 UTF-16LE UTF-16BE UTF-32LE UTF-32BE ISO-8859-1 EUC-JP].each do |encoding|
      ways(text.encode(encoding)).each { |string| assert_equal text, EncodedString.new(string, 'UTF-8').to_s, encoding }
    end
  end

  # Upstream raises, and the whole report with all other failures is lost.
  def test_bytes_that_mean_nothing_in_utf16
    ways("a\xD8".b.force_encoding('UTF-16BE') + 'b'.encode('UTF-16BE')).each do |string|
      converted = EncodedString.new(string, 'UTF-8').to_s

      assert_predicate converted, :valid_encoding?
      assert converted.end_with?('b')
    end
    ways("ab\xD8\x00".b.force_encoding('UTF-16BE')).each do |string|
      assert_equal "\u6162?", EncodedString.new(string, 'UTF-8').to_s
    end
  end

  def test_a_report_is_the_same_whichever_process_an_example_fails_in
    skip unless Process.respond_to?(:fork)

    spec = <<~'RUBY'
      RSpec.describe('a') do
        it('x') { expect(1).to eq 2 }
        it('y') { raise "h\u00e9llo\nyou".encode('UTF-16LE') }
        it('z') { raise "\xFFb" }
        it('causes') { begin; raise 'cause'; rescue; raise 'effect'; end }
      end
      RSpec.describe('b') { it('ok') {} }
    RUBY
    serial, parallel = %w[1 2].map { |workers| run_spec(spec, env: { 'FAST_RSPEC_WORKERS' => workers }).normalized }

    assert_includes serial, "RuntimeError:\n       h\u00e9llo\n       you\n"
    assert_match(/Caused by: ---\n.*\n *#   cause\n/, serial)
    assert_equal serial, parallel
  end
end
