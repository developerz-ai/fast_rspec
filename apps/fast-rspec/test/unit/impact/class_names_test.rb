# frozen_string_literal: true

require 'test_helper'
require 'fileutils'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# `--failed` and `--changed` with Minitest classes that are not to be found again by a file and a name: one that is
# spread over two files, one whose tests another file defines, several of one name, one called after an object. All that
# need lib/two.rb have to run once that is broken, and no other.
class ClassNamesTest < Minitest::Test
  EXE = File.expand_path('../../../exe/fast_rspec', __dir__)
  NEEDS_TWO = "require './lib/two'; assert Two.ok"

  FILES = {
    'lib/two.rb' => "module Two\n  def self.ok = true\nend\n",
    'test/a_test.rb' => <<~RUBY,
      require 'minitest/spec'
      module Shared
        def self.included(base) = base.it('is shared') { check }
      end
      describe('A') { include Shared; def check = assert(true) }
      describe('Order') { it('a') { assert true } }
      class FooTest < Minitest::Test
        def test_a = assert(true)
      end
    RUBY
    'test/b_test.rb' => <<~RUBY,
      require './test/a_test'
      describe('B') { include Shared; def check = (#{NEEDS_TWO}) }
      describe('Order') { it('b1') { #{NEEDS_TWO} } }
      describe('Order') { it('b2') { assert true } }
      class FooTest < Minitest::Test
        def test_b = (#{NEEDS_TWO})
      end
    RUBY
    'test/c_test.rb' => <<~RUBY,
      require 'minitest/spec'
      Policy = Class.new
      describe(Policy.new) { it('c') { #{NEEDS_TWO} } }
      class CTest < Minitest::Test
        def test_c = assert(true)
      end
    RUBY
    'test/d_test.rb' => "class DTest < Minitest::Test\n  def test_d = assert(true)\nend\n"
  }.freeze
  FAILURES = 4

  # rubocop:disable Minitest/MultipleAssertions -- each step begins where the one before has ended
  def test_changed
    skip 'needs worker processes' unless Process.respond_to?(:fork)

    in_project do
      assert_equal 0, failed_in('--changed')
      broken do
        assert_equal FAILURES, failed_in
        assert_equal FAILURES, failed_in('--changed')
        assert_equal FAILURES, failed_in('--changed')
      end

      assert_equal [0, 0], [failed_in('--changed'), failed_in('--changed')]
      assert_match(/none of 4 test files/, @output)
    end
  end

  # Those that are filed under a file that nobody has asked for run as well, and what has not run is not forgotten.
  def test_changed_with_a_path
    skip 'needs worker processes' unless Process.respond_to?(:fork)

    in_project do
      failed_in('--changed')
      broken do
        assert_equal 3, failed_in('--changed', 'test/b_test.rb')
        assert_equal FAILURES, failed_in('--changed')
      end
    end
  end

  def test_failed
    in_project do
      broken do
        assert_equal FAILURES, failed_in
        assert_equal FAILURES, failed_in('--failed')
        assert_equal 3, failed_in('--failed', 'test/b_test.rb')
        refute_match(/DTest/, @output)
      end

      assert_equal [0, 0], [failed_in('--failed'), failed_in('--failed')]
      assert_match(/nothing to run/, @output)
    end
  end

  # rubocop:enable Minitest/MultipleAssertions

  private

  def failed_in(*)
    env = { 'FAST_RSPEC_WORKERS' => '2', 'FAST_RSPEC_PARTITION' => nil, 'TEST_ENV_NUMBER' => nil }
    @output, status = Open3.capture2e(env, RbConfig.ruby, EXE, *, '--verbose')
    count = @output[/ (\d+) failures, 0 errors/, 1].to_i

    assert_equal count.zero?, status.success?, @output
    count
  end

  def broken
    File.write('lib/two.rb', FILES['lib/two.rb'].sub('true', 'false'))
    yield
    File.write('lib/two.rb', FILES['lib/two.rb'])
  end

  def in_project(&)
    Dir.mktmpdir do |dir|
      FILES.merge('tmp/.keep' => '').each do |file, content|
        FileUtils.mkdir_p(File.dirname(File.join(dir, file)))
        File.write(File.join(dir, file), content)
      end
      Dir.chdir(File.realpath(dir), &)
    end
  end
end
