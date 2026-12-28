# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/impact'
require 'fileutils'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# `fast_rspec --changed` as a program, in small projects that somebody edits between its runs.
class ChangedRunTest < Minitest::Test
  EXE = File.expand_path('../../../exe/fast_rspec', __dir__)

  PROJECT = {
    'lib/cart.rb' => "class Cart\n  LIMIT = 2\n  def total = Price.new.net\nend\n",
    'lib/price.rb' => "class Price\n  def net\n    1\n  end\nend\n",
    'lib/label.rb' => "class Label\n  def text = 'a'\nend\n",
    'config/a.yml' => "a: 1\n",
    'tmp/.keep' => ''
  }.freeze
  SPECS = {
    'spec/spec_helper.rb' => "%w[cart price label].each { |name| require_relative \"../lib/\#{name}\" }\n",
    'spec/cart_spec.rb' => "require 'spec_helper'\nRSpec.describe(Cart) { it { expect(Cart.new.total).to eq 1 } }\n",
    'spec/label_spec.rb' => "require 'spec_helper'\nRSpec.describe(Label) { it { expect(Label.new.text).to eq 'a' } }\n"
  }.freeze
  TESTS = {
    'test/test_helper.rb' => SPECS['spec/spec_helper.rb'],
    'test/cart_test.rb' => "require 'test_helper'\nclass CartTest < Minitest::Test\n  " \
                           "def test_a = assert_equal(1, Cart.new.total)\nend\n",
    'test/label_test.rb' => "require 'test_helper'\nclass LabelTest < Minitest::Test\n  " \
                            "def test_a = assert_equal('a', Label.new.text)\nend\n"
  }.freeze

  def setup
    skip 'needs forked workers and Prism' unless FastRspec::Impact.obstacle.nil?
  end

  # rubocop:disable Minitest/MultipleAssertions -- each step begins where the one before has ended
  def test_what_fails_runs_until_it_passes
    in_project(PROJECT, SPECS) do
      changed
      edit('lib/price.rb', '1', "raise 'x'")

      assert_equal ['1 of 2 test files: lib/price.rb changed', 1, false], changed
      assert_equal ['1 of 2 test files: 1 yet to pass', 1, false], changed
      edit('lib/price.rb', "raise 'x'", '1')

      assert_equal ['1 of 2 test files: 1 yet to pass', 1, true], changed
      assert_equal ['none of 2 test files, as nothing has changed that they need', 0, true], changed
    end
  end

  # With the syntax error nobody could load the file, but what it is for is known from before.
  def test_a_file_that_only_what_has_failed_needs
    spec = "RSpec.describe('x') { it { load('lib/lazy.rb') && expect(Lazy.new.value).to(eq(1)) } }\n"
    in_project(PROJECT, SPECS, 'lib/lazy.rb' => "class Lazy\n  def value = 1\nend\n", 'spec/lazy_spec.rb' => spec) do
      changed
      %w[2 end].each do |mistake|
        edit('lib/lazy.rb', '= 1', "= #{mistake}")

        assert_equal ['1 of 3 test files: lib/lazy.rb changed', 1, false], changed
        edit('lib/lazy.rb', "= #{mistake}", '= 1')

        assert_equal ['1 of 3 test files: 1 yet to pass', 1, true], changed
      end
    end
  end

  # Only one of the file's two groups needs what has changed, and nobody asks for that file.
  def test_what_should_have_run_is_not_forgotten
    twice = "RSpec.describe('x') { it { expect(File.read('lib/label.rb')).to be } }\nRSpec.describe('y') { it { } }\n"
    in_project(PROJECT, SPECS, 'spec/twice_spec.rb' => twice) do
      changed
      edit('lib/label.rb', "'a'", "'a'.dup")

      assert_equal 'none of 1 test files, as nothing has changed that they need', changed('spec/cart_spec.rb').first
      changed('spec/label_spec.rb')

      assert_equal ['1 of 3 test files: 1 yet to pass', 2, true], changed
      FileUtils.rm('spec/twice_spec.rb')
      changed

      assert_equal ['none of 2 test files, as nothing has changed that they need', 0, true], changed
    end
  end

  def test_only_what_a_change_can_affect_runs
    { SPECS => 'spec/%s_spec.rb', TESTS => 'test/%s_test.rb' }.each do |suite, name|
      in_project(PROJECT, suite) do
        assert_equal ['all 2 test files, as nothing is known here yet', 2, true], changed
        edit('lib/price.rb', '1', '1 + 0')

        assert_equal ['1 of 2 test files: lib/price.rb changed', 1, true], changed
        edit('lib/cart.rb', '2', '3')

        assert_equal ['all 2 test files: lib/cart.rb changed', 2, true], changed
        edit(format(name, 'label'), 'text', 'text.dup')

        assert_equal ["1 of 2 test files: #{format(name, 'label')} changed", 1, true], changed
        FileUtils.cp(format(name, 'label'), format(name, 'other'))
        edit(format(name, 'other'), 'Label', 'Other') if suite == TESTS

        assert_equal ['1 of 3 test files: nothing is known of 1', 1, true], changed
      end
    end
  end

  # An option for other tests, and paths, leave what is known of the others alone.
  def test_with_paths_and_options
    in_project(PROJECT, SPECS) do
      changed

      assert_equal ['all 1 test files: nothing is known of 1', 1, true], changed('spec/cart_spec.rb', '-e', 'Cart')
      edit('lib/label.rb', "'a'", "'a'.dup")

      assert_equal 'none of 1 test files, as nothing has changed that they need',
                   changed('spec/cart_spec.rb', '-e', 'Cart').first
      assert_equal ['all 2 test files: lib/label.rb changed; nothing is known of 1', 2, true], changed('--seed', '1')
    end
  end

  # In one process the second one to ask would get what the first has found, and not be seen to need the file.
  def test_what_is_kept_in_memory_is_found_out_by_each_test
    lib = { 'lib/settings.rb' => "class Settings\n  def self.all = @all ||= Source.new.read\nend\n",
            'lib/source.rb' => "class Source\n  def read = 1\nend\n" }
    specs = %w[a b].to_h do |name|
      ["spec/#{name}_spec.rb", "RSpec.describe('#{name}') { it { expect(Settings.all).to eq 1 } }\n"]
    end
    in_project(lib, specs, '.rspec' => '-r ./lib/settings -r ./lib/source', 'tmp/.keep' => '') do
      changed('-n', '1')
      edit('lib/source.rb', '1', '1 + 0')

      assert_equal ['all 2 test files: lib/source.rb changed', 2, true], changed
    end
  end

  def test_what_a_test_reads_or_has_another_program_do
    specs = { 'read' => "File.read('lib/label.rb')", 'open' => "File.open('lib/label.rb', &:gets)",
              'run' => "system('true')" }.to_h do |name, code|
      ["spec/#{name}_spec.rb", "RSpec.describe('x') { it { expect(#{code}).to be } }\n"]
    end
    in_project(PROJECT, SPECS, specs) do
      changed
      edit('lib/price.rb', '1', '1 + 0')

      assert_equal ['2 of 5 test files: lib/price.rb changed', 2, true], changed
      edit('lib/label.rb', "'a'", "'a'.dup")

      assert_equal ['4 of 5 test files: lib/label.rb changed', 4, true], changed
    end
  end

  # A Gemfile may do so, by way of a gemspec that asks for the version. A README is there to be read.
  def test_what_was_loaded_before_the_suite_or_never
    lib = { 'lib/version.rb' => "V = 1\n", 'lib/unused.rb' => '', 'README.md' => '' }
    in_project(PROJECT, SPECS, lib) do
      changed(before: 'lib/version')
      %w[lib/unused.rb README.md].each { |file| File.write(file, 'x') }

      assert_equal 'none of 2 test files, as nothing has changed that they need', changed(before: 'lib/version').first
      edit('lib/version.rb', '1', '2')

      assert_equal 'all 2 test files: lib/version.rb changed', changed(before: 'lib/version').first
    end
  end

  # A temporary project has nothing in the user's cache either.
  def test_without_a_place_for_a_record
    in_project(PROJECT.except('tmp/.keep'), SPECS) do
      out, status = run_command('--changed')

      assert_predicate status, :success?
      assert_match(/^fast_rspec: there is no place here to keep what --changed has learned/, out)
      refute_path_exists 'tmp'
    end
  end

  # All have to run, and in this order the one that is about it would be the last.
  def test_what_is_nearest_to_the_change_runs_first
    specs = %w[a b c d e f].to_h do |name|
      code = name == 'f' ? 'Label.new.text' : 'true'
      code += "; File.write('tmp/order', '#{name}', mode: 'a')"
      ["spec/#{name}_spec.rb", "require 'spec_helper'\nRSpec.describe('x') { it { #{code} } }\n"]
    end
    in_project(PROJECT, SPECS.slice('spec/spec_helper.rb'), specs) do
      changed
      edit('lib/label.rb', 'class Label', "class Label\n  A = 1")
      File.delete('tmp/order')

      assert_equal 'all 6 test files: lib/label.rb changed', changed('-n', '2', '--order', 'defined').first
      assert_includes File.read('tmp/order')[0, 2], 'f'
    end
  end

  # As by --watch, which has something newer to run.
  def test_a_run_that_is_told_to_end_keeps_what_has_passed
    ending = "main = Process.pid\nat_exit { Process.kill('TERM', main) && sleep if Process.pid == main }\n"
    in_project(PROJECT, SPECS, 'spec/spec_helper.rb' => SPECS['spec/spec_helper.rb'] + ending) do
      assert_equal ['all 2 test files, as nothing is known here yet', 2], changed.first(2)
      assert_equal 'none of 2 test files, as nothing has changed that they need', changed.first
    end
  end

  # Which version of the file its own tests have seen, nobody knows. The others share what was loaded before.
  def test_an_edit_while_the_tests_run
    { "= 'a'" => ["= 'a'.dup", '2 of 3'], 'Label' => ["Label\n  X = 1", 'all 3'] }.each do |before, (after, files)|
      edits = "File.write('lib/label.rb', File.read('lib/label.rb').sub(#{before.inspect}, #{after.inspect}))"
      in_project(PROJECT, SPECS.merge('spec/edit_spec.rb' => "RSpec.describe('e') { it { #{edits} } }\n")) do
        changed

        assert_equal "#{files} test files: lib/label.rb changed", changed.first
      end
    end
  end

  def test_what_the_tests_write_is_no_edit_if_git_ignores_it
    skip 'needs git' unless system('git', '--version', out: File::NULL)

    writes = "RSpec.describe('w') { it { %w[out seen].each { |name| File.write(name, rand.to_s) } } }\n"
    in_project(PROJECT, SPECS.merge('spec/w_spec.rb' => writes, 'out' => '', 'seen' => '', '.gitignore' => "out\n")) do
      system('git', 'init', '--quiet')
      changed

      assert_equal 'all 3 test files: seen changed', changed.first
    end
  end

  def test_other_runs_write_nothing_new
    in_project(PROJECT, SPECS, TESTS) do
      run_command('-n', '2')

      assert_equal %w[tmp/fast_rspec/runtime.log], Dir['tmp/fast_rspec/*']
      run_command('--changed')

      assert_equal %w[changed-minitest changed-rspec runtime.log], Dir.children('tmp/fast_rspec').sort
    end
  end

  # Two groups that want the same file for a while, as each has a worker to itself.
  def test_what_passed_only_alone_is_named
    clash = "it('a') { File.open('x', File::CREAT | File::EXCL).close; sleep 0.5; File.delete('x') }"
    in_project('spec/a_spec.rb' => "2.times { |i| RSpec.describe(i.to_s) { #{clash} } }\n", 'tmp/.keep' => '') do
      out, status = run_command('--changed', env: { 'FAST_RSPEC_WORKERS' => '2' })

      assert_equal [true, '2 examples, 0 failures'], [status.success?, out[/^\d+ examples.*/]], out
      assert_match(/^Failed with other tests around, passed alone.*\n  \S+\[[12]\]: [01] a: Errno::EEXIST/, out)
    end
  end

  def test_where_it_is_not_to_be_had
    in_project(PROJECT, SPECS) do
      [[{ 'FAST_RSPEC_POOL' => 'thread' }, []], [{}, ['--partition', '1/2']], [{ 'FAST_RSPEC_PARTITION' => '1/2' }, []],
       [{}, ['--failed']]].each do |env, args|
        out, status = run_command('--changed', *args, env: env)

        assert_equal 64, status.exitstatus, out
        assert_match(/\Afast_rspec: .*--changed/, out)
      end
    end
  end
  # rubocop:enable Minitest/MultipleAssertions

  private

  # What it says about its choice, the number of tests that ran, and whether all is well.
  def changed(*, before: nil)
    out, status = run_command('--changed', *, before: before)
    [out[/--changed: (.*)$/, 1], out[/^(\d+) (?:examples?|runs),/, 1].to_i, status.success?]
  end

  # `before` is a file for Ruby to load first.
  def run_command(*, env: {}, before: nil)
    env = { 'FAST_RSPEC_WORKERS' => nil, 'FAST_RSPEC_POOL' => nil, 'FAST_RSPEC_PARTITION' => nil,
            'SPEC_OPTS' => nil }.merge(env)
    Open3.capture2e(env, RbConfig.ruby, *("-r./#{before}" if before), EXE, *)
  end

  def edit(file, before, after)
    text = File.read(file)

    assert_includes text, before
    File.write(file, text.sub(before) { after })
  end

  def in_project(*files, &)
    Dir.mktmpdir do |dir|
      files.reduce(:merge).each do |file, content|
        FileUtils.mkdir_p(File.dirname(File.join(dir, file)))
        File.write(File.join(dir, file), content)
      end
      Dir.chdir(File.realpath(dir), &)
    end
  end
end
