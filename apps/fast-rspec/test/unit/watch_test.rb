# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/watch'
require 'fileutils'
require 'pty' if Process.respond_to?(:fork)
require 'rbconfig'
require 'timeout'
require 'tmpdir'

# `fast_rspec --watch` as a program, in small projects that somebody edits meanwhile.
class WatchTest < Minitest::Test
  EXE = File.expand_path('../../exe/fast_rspec', __dir__)
  LIB = "class Price\n  def net = 1\nend\n"
  SPEC = <<~RUBY
    require_relative '../lib/price'
    RSpec.describe('price') { it { expect(Price.new.net).to eq 1 } }
  RUBY
  # Goes on once it may.
  SLOW = <<~RUBY
    require_relative '../lib/price'
    RSpec.describe('slow') do
      it do
        Price.new.net
        File.write('tmp/up', '')
        sleep 0.01 while File.exist?('tmp/wait')
      ensure
        File.write('tmp/cleaned', '')
      end
    end
  RUBY
  PROJECT = { 'lib/price.rb' => LIB, 'spec/price_spec.rb' => SPEC, 'tmp/.keep' => '',
              'spec/other_spec.rb' => "RSpec.describe('o') { it { } }\n" }.freeze
  ENVIRONMENT = %w[FAST_RSPEC_WORKERS FAST_RSPEC_POOL FAST_RSPEC_PARTITION SPEC_OPTS TEST_ENV_NUMBER BUNDLE_GEMFILE]
                .to_h { |name| [name, nil] }.freeze

  # The program, and what it says.
  Watched = Struct.new(:pid, :output, :input) do
    # All that is new up to a line like this one.
    def wait(last = /waiting for a change/)
      said = +''
      said << (line || raise("nothing after this:\n#{said}")) until said.match?(last)
      said.delete("\r")
    end

    def line = Timeout.timeout(LIMIT) { output.gets }
    def type(keys) = input.write(keys)
    def signal(name) = Process.kill(name, pid)
    def status = @status ||= Timeout.timeout(LIMIT) { Process.wait2(pid).last }

    def wait_for(file)
      Timeout.timeout(LIMIT) { sleep 0.01 until File.exist?(file) }
    end
  end

  # Seconds. What waits here for somebody else must not wait for good.
  LIMIT = 60

  def setup
    skip 'needs forked workers and Prism' unless FastRspec::Impact.obstacle.nil?
  end

  # rubocop:disable Minitest/MultipleAssertions -- each step begins where the one before has ended
  def test_a_save_runs_what_it_affects_until_it_passes
    watching(PROJECT) do |watch|
      assert_match(/--changed: all 2 test files.*2 examples, 0 failures.*--watch: passed, waiting for a change$/m,
                   watch.wait)
      File.write('lib/price.rb', LIB.sub('1', '2'))

      assert_match(%r{: 1 of 2 test files: lib/price.rb changed.*1 example, 1 failure.*: failed with status 1, }m,
                   watch.wait)
      File.write('lib/price.rb', LIB.sub('1', '('))

      assert_match(/SyntaxError.*: failed with status 1, /m, watch.wait)
      File.write('lib/price.rb', LIB)

      assert_match(/: 1 of 2 test files: 1 yet to pass.*1 example, 0 failures.*: passed, /m, watch.wait)
      watch.signal('TERM')

      assert_equal 'TERM', Signal.signame(watch.status.termsig)
    end
  end

  # What has passed by then is not forgotten, and what was running has cleaned up.
  def test_a_save_during_a_run_comes_first
    watching(PROJECT.merge('spec/slow_spec.rb' => SLOW, 'tmp/wait' => '')) do |watch|
      watch.wait_for('tmp/up')
      File.write('spec/other_spec.rb', "RSpec.describe('o') { it { }; it { } }\n")
      seen = watch.wait(/comes first$/)
      File.delete('tmp/wait')

      assert_includes seen, 'fast_rspec: --watch: spec/other_spec.rb changed, which comes first'
      assert_match(/--changed: [23] of 3 test files: .*passed, /m, watch.wait)
      assert_path_exists 'tmp/cleaned'
    end
  end

  def test_an_interrupt_ends_the_run_and_the_next_one_the_watch
    watching(PROJECT.merge('spec/slow_spec.rb' => SLOW, 'tmp/wait' => '')) do |watch|
      watch.wait_for('tmp/up')
      watch.signal('INT')
      File.delete('tmp/wait')

      assert_match(/^RSpec is shutting down.*--watch: interrupted, waiting for a change$/m, watch.wait)
      watch.signal('INT')

      assert_equal 130, watch.status.exitstatus
    end
  end

  # Nobody else would end them. A signal for the whole group, as from a terminal or `timeout`, is none for them.
  def test_a_watch_that_is_told_to_end_takes_its_run_along
    watching(PROJECT.merge('spec/slow_spec.rb' => SLOW, 'tmp/wait' => '')) do |watch|
      watch.wait_for('tmp/up')
      Process.kill('TERM', -watch.pid)

      assert_equal 'TERM', Signal.signame(watch.status.termsig)
      assert_path_exists 'tmp/cleaned'
      nil while watch.line # until nobody has the output open any more
    end
  end

  def test_keys
    watching({ 'test/a_test.rb' => "class ATest < Minitest::Test\n  def test_a = flunk\nend\n", 'tmp/.keep' => '' },
             terminal: true) do |watch|
      assert_match(/: failed with status 1, waiting for a change, or a key: Enter/, watch.wait)
      { 'f' => '--failed: 1 test class or group in', "\r" => '--changed: all 1 test files: 1 yet to pass',
        'xa' => /\ARun options/ }.each do |keys, expected|
        watch.type(keys)

        assert_match expected, watch.wait
      end
      watch.type('q')

      assert_equal 0, watch.status.exitstatus
    end
  end
  # rubocop:enable Minitest/MultipleAssertions

  # Another process, as this one has the old one loaded.
  def test_a_bundle_that_has_changed
    in_project('Gemfile' => '', 'Gemfile.lock' => "a\n", 'lib/x.rb' => '') do
      with_gemfile do
        watch = FastRspec::Watch.new([])
        started = []
        FastRspec::Watch::Run.stub(:new, ->(_args, fresh:) { started << fresh }) do
          watch.send(:begin_run)
          File.write('Gemfile.lock', "b\n")
          watch.send(:begin_run)
        end

        assert_equal [false, true], started
      end
    end
  end

  # As a test does that writes a file which git does not ignore.
  def test_a_file_that_changes_in_every_run
    in_project('lib/x.rb' => '') do
      watch = FastRspec::Watch.new([])
      watch.send(:learn)
      heeded = nil
      _out, err = capture_io do
        heeded = Array.new(FastRspec::Watch::CIRCLES + 1) { during_a_run(watch) { watch.send(:notice, %w[seen]) } }
      end

      assert_equal [true] * (FastRspec::Watch::CIRCLES - 1), heeded.take_while(&:itself)
      assert_equal 1, err.scan(/seen changed in each of the last \d+ runs, as if the tests wrote it/).size
    end
  end

  private

  def during_a_run(watch)
    run = FastRspec::Watch::Run.allocate
    run.define_singleton_method(:signal) { |_name| nil }
    watch.instance_variable_set(:@run, run)
    yield
  end

  def watching(files, terminal: false)
    in_project(files) do
      watch = terminal ? in_a_terminal : in_a_pipe
      yield watch
    ensure
      Process.kill('KILL', -watch.pid) unless watch.nil? || watch.instance_variable_get(:@status)
    end
  end

  def in_a_pipe
    output, writer = IO.pipe
    pid = Process.spawn(ENVIRONMENT, RbConfig.ruby, EXE, '--watch',
                        in: File::NULL, %i[out err] => writer, pgroup: true)
    writer.close
    Watched.new(pid, output)
  end

  def in_a_terminal
    output, input, pid = PTY.spawn(ENVIRONMENT, RbConfig.ruby, EXE, '--watch')
    Watched.new(pid, output, input)
  end

  def with_gemfile
    before = ENV.fetch('BUNDLE_GEMFILE', nil)
    ENV['BUNDLE_GEMFILE'] = File.expand_path('Gemfile')
    yield
  ensure
    ENV['BUNDLE_GEMFILE'] = before
  end

  def in_project(files, &)
    Dir.mktmpdir do |dir|
      files.each do |file, content|
        FileUtils.mkdir_p(File.dirname(File.join(dir, file)))
        File.write(File.join(dir, file), content)
      end
      Dir.chdir(File.realpath(dir), &)
    end
  end
end
