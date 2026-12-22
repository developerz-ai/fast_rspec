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

  # Recorded on CRuby 3.4+. Other Rubies print backtraces and hashes their own way, and so does
  # upstream there.
  RECORDED_HERE = RUBY_ENGINE == 'ruby' && RUBY_VERSION >= '3.4'
  POOLS = { 'forked_workers' => 'fork', 'threads' => 'thread' }.freeze

  MODES.each do |name, args|
    define_method(:"test_#{name}_is_printed_as_by_rspec") do
      skip 'the files were recorded on CRuby 3.4+' unless RECORDED_HERE

      assert_same_output(File.read(File.join(GOLDEN, "#{name}.txt")), run_mixed(*args), name)
    end

    # Whatever this Ruby prints serially, the workers print too.
    POOLS.each do |label, pool|
      next if pool == 'fork' && !Process.respond_to?(:fork)

      define_method(:"test_#{name}_is_the_same_from_#{label}") do
        parallel = run_mixed(*args, env: { 'FAST_RSPEC_WORKERS' => '4', 'FAST_RSPEC_POOL' => pool })

        assert_same_output(run_mixed(*args).normalized, parallel, name)
      end
    end
  end

  private

  def run_mixed(*args, env: {})
    with_specs('spec/mixed_spec.rb' => File.read(File.join(GOLDEN, 'mixed_spec.rb'))) do |dir|
      rspec(dir, '-r', File.join(GOLDEN, 'without_coderay.rb'), *args, env: env)
    end
  end

  def assert_same_output(expected, result, name)
    actual = result.normalized
    theirs, ours = expected.lines.zip(actual.lines).find { |lines| lines.uniq.size > 1 }

    # The first difference says more than two whole documents.
    assert_nil(theirs && "#{name} differs: expected #{theirs.inspect}, got #{ours.inspect}")
    assert_equal expected.size, actual.size
  end
end
