# frozen_string_literal: true

require 'test_helper'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# What the commands make of the FAST_RSPEC_ variables, each in a process of its own.
class EnvironmentTest < Minitest::Test
  parallelize_me!

  ROOT = File.expand_path('../..', __dir__)
  LIB = "#{ROOT}/lib".freeze
  RUBY = [RbConfig.ruby, "-I#{LIB}/compat", "-I#{LIB}"].freeze
  FORK = Process.respond_to?(:fork)

  SPEC = "2.times { |i| RSpec.describe(i.to_s) { it('a') {} } }\n"
  TEST = "require 'minitest/autorun'\nclass A < Minitest::Test; def test_a = pass; end\n" \
         "class B < Minitest::Test; def test_b = pass; end\n"

  RSPEC = ["#{ROOT}/exe/rspec"].freeze
  MINITEST = ['test/a_test.rb'].freeze
  BOTH = ["#{ROOT}/exe/fast_rspec"].freeze

  def test_what_no_run_can_go_by_ends_each_command_before_a_test_runs
    { 'FAST_RSPEC_WORKERS' => 'abc', 'FAST_RSPEC_PARTITION' => '9/2' }.each do |name, value|
      [RSPEC, MINITEST, BOTH, ['-rrspec/autorun', 'spec/a_spec.rb']].each do |command|
        next if name == 'FAST_RSPEC_PARTITION' && command.first.start_with?('-') # which takes no part of a suite

        out, err, status = run_suite(command, name => value)

        assert_equal ['', 1, 64], [out, err.lines.size, status], "#{command}: #{err}"
        assert_match(/\Afast_rspec: #{name}.*#{value}.* such as /, err)
      end
    end
  end

  def test_a_number_of_workers_is_a_whole_one_and_none_is_a_serial_run
    assert_equal([64, 64], ['2.5', ' '].map { |value| run_suite(RSPEC, 'FAST_RSPEC_WORKERS' => value).last })
    { '0' => 0, '-3' => -3, '0x2' => 2 }.each do |value, workers|
      assert_equal [workers, ''], ask('FastRspec.configuration.workers', 'FAST_RSPEC_WORKERS' => value)
    end
  end

  def test_the_doctor_ends_like_a_run
    out, err, status = run_suite([*BOTH, 'doctor'], 'FAST_RSPEC_WORKERS' => 'abc')

    assert_equal ['', "fast_rspec: FAST_RSPEC_WORKERS=abc is no number of workers, such as 4\n", 64], [out, err, status]
  end

  # As CI systems pass on a setting without a value.
  def test_an_empty_variable_is_not_set
    names = %w[WORKERS POOL CONFIRM DEBUG DISABLE PARTITION SEQUENCE COVERAGE CLONES].map { |key| "FAST_RSPEC_#{key}" }
    code = 'config = FastRspec.configuration; [config.workers_forced?, config.pool, config.confirm_failures, ' \
           'ENV.keys.grep(/FAST_RSPEC/), config.workers == FastRspec::Runner::Machine.new.processors]'

    assert_equal [[false, FORK && RUBY_ENGINE == 'ruby' ? :fork : :thread, true, [], true], ''],
                 ask(code, names.to_h { |name| [name, ''] })
    [RSPEC, MINITEST].each do |command|
      out, err, status = run_suite(command, names.to_h { |name| [name, ''] }.merge('FAST_RSPEC_WORKERS' => '2'))

      assert_match(/^2 (?:examples|runs)/, out, err)
      assert_equal ['', 0], [err, status]
    end
  end

  # Such a run has been green so far.
  def test_a_wrong_pool_does_not_stop_a_run_that_needs_none
    [RSPEC, MINITEST].each do |command|
      out, err, status = run_suite(command, 'FAST_RSPEC_POOL' => 'forks', 'FAST_RSPEC_WORKERS' => '1')

      assert_match(/^2 (?:examples|runs)/, out)
      assert_equal ["fast_rspec: FAST_RSPEC_POOL=forks is neither fork nor thread\n", 0], [err, status]
    end
  end

  def test_a_wrong_pool_ends_a_run_that_is_to_be_divided
    [RSPEC, MINITEST].each do |command|
      out, err, status = run_suite(command, 'FAST_RSPEC_POOL' => 'forks', 'FAST_RSPEC_WORKERS' => '2')

      refute_match(/^\d+ (?:examples|runs)/, out)
      assert_equal ["fast_rspec: FAST_RSPEC_POOL=forks is neither fork nor thread\n", 64], [err, status]
    end
  end

  IGNORED = { 'FAST_RSPEC_CONFIRM' => 'false', 'FAST_RSPEC_DEBUG' => 'yes', 'FAST_RSPEC_DISABLE' => 'vrc, vcr' }.freeze

  # The test starts a program that loads us, too: a remark in there could be more than a suite expects.
  def test_what_has_no_effect_is_mentioned_once_and_the_run_goes_on
    [RSPEC, MINITEST, BOTH].each do |command|
      out, err, status = run_suite(command, IGNORED)
      lines = err.lines(chomp: true)

      assert_match(/^2 (?:examples|runs)/, out)
      assert_equal [0, 3, 'fast_rspec: FAST_RSPEC_CONFIRM=false is ignored: 0 has the first failure count, ' \
                          'nothing else does'], [status, lines.size, lines.grep(/CONFIRM/).first], err
      assert_match(/ there is no vrc to switch off, only cache, capybara, .*, vcr, warm_up, webmock$/, err)
    end
  end

  def test_what_has_an_effect_stays_for_the_programs_that_a_test_starts
    code = 'FastRspec.configuration.review_environment; ' \
           '[ENV.select { |name, _| name.start_with?("FAST_RSPEC") }, FastRspec.configuration.disabled?(:vcr)]'

    assert_equal [{ 'FAST_RSPEC_DISABLE' => 'vcr' }, true], ask(code, IGNORED).first
    assert_equal [{ 'FAST_RSPEC_CONFIRM' => 'true', 'FAST_RSPEC_DEBUG' => '0' }, false],
                 ask(code, 'FAST_RSPEC_CONFIRM' => 'true', 'FAST_RSPEC_DEBUG' => '0').first
  end

  # Or a name that works would be called unknown.
  def test_all_that_can_be_switched_off_is_known
    code = Dir["#{LIB}/fast_rspec/**/*.rb"].map { |file| File.read(file) }.join
    asked = code.scan(/(?:configuration|config|Isolation)\.(?:disabled|enabled)\?\(:(\w+)\)/).flatten
    names = [*asked, *FastRspec::Batteries::NAMES.keys, *FastRspec::Wiring::NAMES.keys].map(&:to_s).uniq

    assert_empty names - FastRspec::Environment::PARTS
    assert_includes asked, 'databases'
  end

  private

  # What the code, written in Ruby, returns there, and what went to stderr.
  def ask(code, env)
    out, err, = Open3.capture3(clean(env), *RUBY, '-e', "require 'fast_rspec/base'; p(begin; #{code}; end)")
    [eval(out), err] # rubocop:disable Security/Eval -- ours
  end

  # Output, errors and exit status.
  def run_suite(command, env)
    Dir.mktmpdir do |dir|
      { 'spec/a_spec.rb' => SPEC, 'test/a_test.rb' => TEST }.each do |name, content|
        Dir.mkdir(File.join(dir, File.dirname(name)))
        File.write(File.join(dir, name), content)
      end
      out, err, status = Open3.capture3(clean(env), *RUBY, *command, chdir: dir)
      [out, err, status.exitstatus]
    end
  end

  # Nothing of the run that this test is part of.
  def clean(env)
    ENV.keys.grep(/\A(?:FAST_RSPEC_|TEST_ENV_NUMBER|SPEC_OPTS|SEED|MT_CPU)/).to_h { |name| [name, nil] }
       .merge('HOME' => '/nonexistent').merge(env)
  end
end
