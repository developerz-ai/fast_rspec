# frozen_string_literal: true

require 'test_helper'
require_relative 'support/command'

class RSpecCoreCommandTest < Minitest::Test
  include RSpecCore::Command

  SPEC = <<~RUBY
    RSpec.describe 'g' do
      it('one') {}

      it('two', :fast) {}
      context 'n' do
        it('three', speed: 'slow') {}
        it('four') { raise 'x' if ENV['FAIL'] }
      end
    end
  RUBY

  def test_exit_status_of_a_run
    assert_equal 0, run_spec(SPEC).status
    assert_equal 1, run_spec(SPEC, env: { 'FAIL' => '1' }).status
    assert_equal 7, run_spec(SPEC, '--failure-exit-code', '7', env: { 'FAIL' => '1' }).status
  end

  def test_exit_status_without_a_run
    assert_equal 9, run_spec('raise "load"', '--error-exit-code', '9').status
  end

  # Upstream means to take 0 for `--no-fail-fast`, but compares it with a string.
  def test_a_failure_limit_of_zero_stops_like_one
    spec = "RSpec.describe('g') { it('a') {}; 3.times { it('b') { raise 'x' } } }"

    assert_includes run_spec(spec, '--fail-fast=0').out, '2 examples, 1 failure'
    assert_includes run_spec(spec, '--no-fail-fast').out, '4 examples, 3 failures'
  end

  # A configuration setting only: upstream has no command line flag for it.
  def test_fail_if_no_examples
    spec = "RSpec.configure { |c| c.fail_if_no_examples = true }\n#{SPEC}"

    assert_equal [0, 1], [run_spec(spec).status, run_spec(spec, '-e', 'nothing').status]
  end

  # Not to be told from a part without work by the number of its examples.
  def test_a_selection_without_examples_fails_in_every_part
    spec = "RSpec.configure { |c| c.fail_if_no_examples = true }\nRSpec.describe('g') { it('a') {} }"
    statuses = %w[1/1 1/2 2/2].map do |part|
      run_spec(spec, '-e', 'nothing', env: { 'FAST_RSPEC_PARTITION' => part }).status
    end

    assert_equal [1, 1, 1], statuses
  end

  def test_examples_by_line_id_tag_and_name
    { %w[a_spec.rb:2] => %w[one], %w[a_spec.rb:3] => %w[one], %w[a_spec.rb:5] => %w[three four],
      %w[a_spec.rb:7:2] => %w[one four], ['a_spec.rb[1:2,1:3:1]'] => %w[two three],
      ['a_spec.rb[1:3]'] => %w[three four],
      ['a_spec.rb[1:1]', 'a_spec.rb:4'] => %w[one two], %w[a_spec.rb -t fast] => %w[two],
      %w[a_spec.rb -t speed:slow] => %w[three], %w[a_spec.rb -t ~fast -t ~speed] => %w[one four],
      %w[a_spec.rb -e three] => %w[three], %w[a_spec.rb -E ^g.n] => %w[three four] }.each do |args, names|
      with_specs('a_spec.rb' => SPEC) do |dir|
        assert_equal [args, names], [args, rspec(dir, '-fd', *args).out.scan(/^ +(one|two|three|four)$/).flatten]
      end
    end
  end

  def test_options_come_from_files_the_environment_and_the_command_line
    with_specs('a_spec.rb' => SPEC, '.rspec' => "# comment\n--format documentation\n--seed <%= 40 + 2 %>\n",
               '.rspec-local' => '--no-color') do |dir|
      assert_includes rspec(dir, 'a_spec.rb').out, 'Randomized with seed 42'
      assert_includes rspec(dir, 'a_spec.rb', env: { 'SPEC_OPTS' => '--seed 5' }).out, 'Randomized with seed 5'
      assert_equal "....\n", rspec(dir, 'a_spec.rb', '-fp', '--order', 'defined').out.lines[0]
    end
  end

  def test_only_failures_and_next_failure
    config = "RSpec.configure { |c| c.example_status_persistence_file_path = 'status.txt' }\n"
    spec = "#{config}RSpec.describe('g') { 3.times { |i| it(\"e\#{i}\") { raise 'x' if i > 0 && ENV['FAIL'] } } }"
    with_specs('a_spec.rb' => spec) do |dir|
      rspec(dir, 'a_spec.rb', env: { 'FAIL' => '1' })

      assert_includes rspec(dir, 'a_spec.rb', '--next-failure', env: { 'FAIL' => '1' }).out, "\n1 example, 1 failure"
      assert_includes rspec(dir, 'a_spec.rb', '--only-failures').out, "\n2 examples, 0 failures"
      assert_includes rspec(dir, 'a_spec.rb', '--only-failures').out, "\n0 examples, 0 failures"
    end
  end

  # Without fork, bisect talks DRb, as upstream's does, and drb is no default gem since Ruby 3.4.
  def test_bisect_finds_the_examples_that_cause_a_failure
    unless Process.respond_to?(:fork) || system(ENVIRONMENT, RbConfig.ruby, '-e', "require 'drb'", err: File::NULL)
      skip 'the drb gem is not installed'
    end

    spec = <<~RUBY
      RSpec.describe('g') do
        20.times { |i| it("e\#{i}") { $seen = true if i == 3; raise 'x' if i == 17 && $seen } }
      end
    RUBY
    result = run_spec(spec, '--bisect')

    assert_includes result.out, 'rspec ./a_spec.rb[1:4,1:18]'
    assert_equal 0, result.status
  end

  def test_init_does_not_overwrite
    with_specs('.rspec' => "--color\n") do |dir|
      out = rspec(dir, '--init').out

      assert_equal "--color\n", File.read(File.join(dir, '.rspec'))
      assert_includes out, 'create   spec/spec_helper.rb'
      assert_includes File.read(File.join(dir, 'spec/spec_helper.rb')), 'RSpec.configure do |config|'
    end
  end

  def test_autorun_and_programmatic_runs
    script = <<~RUBY
      require 'stringio'
      require 'rspec/core'
      out = StringIO.new
      pid = nil
      RSpec.describe('g') { 9.times { |i| it("e\#{i}") { pid = Process.pid } } }
      status = RSpec::Core::Runner.run([], $stderr, out)
      puts status, pid == Process.pid, out.string.lines[0]
    RUBY
    lib = File.join(ROOT, 'lib')
    # In this process even if workers are asked for.
    out, = Open3.capture2e(ENVIRONMENT.merge('FAST_RSPEC_WORKERS' => '4'), RbConfig.ruby, "-I#{lib}/compat", "-I#{lib}",
                           '-e', script)

    assert_equal "0\ntrue\n.........\n", out
  end
end
