# frozen_string_literal: true

require 'test_helper'
require_relative 'support/command'

# golden/*.txt is what rspec-core 3.13.7 prints for golden/mixed_spec.rb with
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

  # Upstream repeats the line once more for each formatter that has printed the failure before.
  def test_a_second_formatter_names_the_shared_group_once
    spec = "RSpec.shared_examples('x') { it('a') { raise 'b' } }\nRSpec.describe('g') { it_behaves_like 'x' }"

    assert_equal 1, run_spec(spec, '-fd', '--out', 'doc.txt', '-fp').out.scan('Shared Example Group: "x"').size
  end

  def test_a_skip_after_a_failure_reads_as_with_rspec
    spec = "RSpec.describe('g') { it('a') { raise 'b' }\nafter { skip 'reason' } }"

    assert_includes run_spec(spec).out, <<-TEXT
     1.2) Failure/Error: after { skip 'reason' } }
            RSpec::Core::Pending::SkipDeclaredInExample
    TEXT
  end

  def test_dots_take_a_color_that_is_configured_while_they_are_printed
    spec = <<~RUBY
      RSpec.configuration.color_mode = :on
      RSpec.describe('g') do
        it('a') {}
        it('b') { RSpec.configuration.success_color = :blue }
        it('c') {}
        it('d') { RSpec.configuration.color_mode = :off }
      end
    RUBY

    assert_match(/^\e\[32m\.\e\[0m(\e\[34m\.\e\[0m){2}\.$/, run_spec(spec, '--order', 'defined').out)
  end

  MODES.each do |name, args|
    define_method(:"test_#{name}_is_printed_as_by_rspec") do
      skip 'the files were recorded on CRuby 3.4+' unless RECORDED_HERE

      assert_same_output(golden(name), run_mixed(*args), name)
    end

    # Whatever this Ruby prints serially, the workers print too.
    POOLS.each do |label, pool|
      next if pool == 'fork' && !Process.respond_to?(:fork)

      define_method(:"test_#{name}_is_the_same_from_#{label}") do
        parallel = run_mixed(*args, env: { 'FAST_RSPEC_WORKERS' => '4', 'FAST_RSPEC_POOL' => pool })

        # Where the files were recorded, the test above holds the serial run to them.
        serial = RECORDED_HERE ? golden(name) : run_mixed(*args).normalized

        assert_same_output(serial, parallel, name)
      end
    end
  end

  private

  def golden(name) = File.read(File.join(GOLDEN, "#{name}.txt"))

  def run_mixed(*args, env: {})
    with_specs('spec/mixed_spec.rb' => File.read(File.join(GOLDEN, 'mixed_spec.rb'))) do |dir|
      # In the JVM of the tests, their frames would be in the backtraces.
      rspec(dir, '-r', File.join(GOLDEN, 'without_coderay.rb'), *args, env: env, own_process: true)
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
