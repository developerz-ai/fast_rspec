# frozen_string_literal: true

require 'test_helper'
require_relative 'support/command'

# golden/*.txt is what rspec-core 3.13.6 prints for golden/mixed_spec.rb with
# golden/without_coderay.rb loaded, times replaced.
class RSpecCoreFormattersTest < Minitest::Test
  include RSpecCore::Command

  GOLDEN = File.join(__dir__, 'golden')
  MODES = {
    'progress' => %w[-fp], 'documentation' => %w[-fd], 'json' => %w[-fj], 'html' => %w[-fh], 'failures' => %w[-ff],
    'color' => %w[-fd --force-color], 'random' => %w[-fd --order rand:42], 'fail_fast' => %w[-fd --fail-fast=2],
    'filtered' => %w[-fd -e shares], 'dry_run' => %w[-fd --dry-run]
  }.freeze

  MODES.each do |name, args|
    define_method(:"test_#{name}_is_printed_as_by_rspec") { assert_golden(name, run_mixed(*args)) }

    next unless Process.respond_to?(:fork)

    define_method(:"test_#{name}_is_the_same_from_forked_workers") do
      assert_golden(name, run_mixed(*args, env: { 'FAST_RSPEC_WORKERS' => '4', 'FAST_RSPEC_POOL' => 'fork' }))
    end

    define_method(:"test_#{name}_is_the_same_from_threads") do
      assert_golden(name, run_mixed(*args, env: { 'FAST_RSPEC_WORKERS' => '4', 'FAST_RSPEC_POOL' => 'thread' }))
    end
  end

  private

  def run_mixed(*args, env: {})
    with_specs('spec/mixed_spec.rb' => File.read(File.join(GOLDEN, 'mixed_spec.rb'))) do |dir|
      rspec(dir, '-r', File.join(GOLDEN, 'without_coderay.rb'), *args, env: env)
    end
  end

  def assert_golden(name, result)
    path = File.join(GOLDEN, "#{name}.txt")
    expected = engine_neutral(File.read(path))
    actual = engine_neutral(result.normalized)
    theirs, ours = expected.lines.zip(actual.lines).find { |lines| lines.uniq.size > 1 }

    # The first difference says more than two whole documents.
    assert_nil(theirs && "#{name} differs from rspec: expected #{theirs.inspect}, got #{ours.inspect}")
    assert_equal expected.size, actual.size
  end

  # The files hold what upstream prints on CRuby. Other Rubies name the frames of a backtrace
  # their own way ("block in <main>"), and upstream prints those just the same.
  def engine_neutral(text)
    return text if RUBY_ENGINE == 'ruby'

    text.gsub(/(:in )(?:'|&#39;|\\?')(?:(?!'|&#39;|\\?").)*(?:'|&#39;)/, '\\1FRAME')
  end
end
