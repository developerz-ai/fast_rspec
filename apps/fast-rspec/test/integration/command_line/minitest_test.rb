# frozen_string_literal: true

require_relative 'helper'

class MinitestCommandLineTest < Minitest::Test
  include CommandLineHelper

  LEGACY = Minitest.legacy_api?
  TESTS = Dir["#{__dir__}/tests/*.rb"].to_h do |path|
    [File.basename(path, '.rb'), "require 'minitest/autorun'\n#{File.read(path)}"]
  end.freeze
  GOOD = <<~RUBY
    require 'minitest/autorun'
    class GoodTest < Minitest::Test
      def test_x = assert(true)
      def test_y = refute(false)
    end
    class OtherTest < Minitest::Test
      def test_z = assert_empty([])
    end
  RUBY

  PROGRESS = /(?<=^# Running:\n\n).*?(?=^Finished in )/m
  REPORTS = /^ +\d+\) .*(?=^\d+ runs, )/m

  # Classes that ran in parallel are reported in the order in which they finished. Nothing else is:
  # not the tests of one class, and not what is said about each.
  def comparable(text, stack)
    return text unless stack == :parallel

    text.sub(PROGRESS) { |lines| by_class(lines.gsub(/^[.EFS]+$/) { |dots| dots.chars.sort.join }.lines).join }
        .sub(REPORTS) { |reports| by_class(reports.split(/^ +\d+\) /)).join('  N) ') }
  end

  def by_class(parts)
    parts.each_with_index.sort_by { |part, index| [part[/^[^#\n]+(?=#test_)/].to_s, index] }.map(&:first)
  end

  def assert_same_file(test, args = '--seed 1', **)
    assert_same_as_upstream("ruby -Itest test/a_test.rb #{args}", { 'test/a_test.rb' => test }, **)
  end

  # The reports of a class are the same lines as another's, in the wrong places.
  def test_a_failure_with_the_message_of_another_is_noticed
    test = <<~RUBY
      require 'minitest/autorun'
      MESSAGES = ENV['FAST_RSPEC_WORKERS'] == '3' ? %w[one two] : %w[two one]
      class A < Minitest::Test; def test_a = flunk(MESSAGES[0]); end
      class B < Minitest::Test; def test_b = flunk(MESSAGES[1]); end
    RUBY
    difference = assert_raises(Minitest::Assertion) { assert_same_file(test) }

    assert_includes difference.message, 'stdout of `ruby -Itest test/a_test.rb --seed 1`, parallel.'
  end

  # The run options of --help are one list for all of them.
  <<~ARGUMENTS.each_line(chomp: true) do |args|
    -v
    -q
    -vv
    -p
    -n test_a_pass
    -n /a_/
    -n '/fail|skip/'
    --name=/fail/
    -n test_nope
    -n test_a_pas
    -n MixedTest#test_a_pass
    -n /MixedTest/
    -n '/MixedTest#test_[ab]/'
    -i /a_/
    -e /fail/
    -e /./
    --exclude test_a_pass
    -x /fail/
    -S .
    -S FE
    --skip S
    --show-skips
    -v --show-skips
    -W
    -Werror
    -W error
    --no-plugins
    --wat
    --fail-fast
    -a
    -b
    -j 2
    --server 1
  ARGUMENTS
    define_method("test_ruby #{args}") { assert_same_file(TESTS['mixed'], "#{args} --seed 1") }
  end

  (TESTS.keys - ['mixed']).each do |name|
    define_method("test_what_it_prints_about #{name}") { assert_same_file(TESTS[name], '--seed 1 -v') }
  end

  def test_the_environment
    [{ 'TESTOPTS' => '-v' }, { 'MT_NO_SKIP_MSG' => '1' }, { 'MT_NO_PLUGINS' => '1' }].each do |env|
      assert_same_file(TESTS['mixed'], env: env)
    end
    assert_same_file(TESTS['mixed'], '', env: { 'SEED' => '7' })
    assert_same_file(TESTS['mixed'], '--seed abc')
  end

  # Minitest 6 answers --help and leaves with `exit!`, which loses what a pipe has not got yet.
  # And 5.27.0 calls itself 5.26.2.
  ['', '-v', '--help', *('--version' unless LEGACY)].each do |args|
    define_method("test_a_terminal #{args}") do
      assert_same_file(GOOD, "--seed 1 #{args}", terminal: true)
      next if LEGACY

      assert_same_as_upstream("minitest #{args}", SUITE, env: { 'SEED' => '1' }, terminal: true)
    end
  end

  {
    'nothing' => '',
    'an empty class' => 'class E < Minitest::Test; end',
    'a syntax error' => "class E < Minitest::Test\n def x(\nend\n",
    'a missing library' => "require 'nope_nope'",
    'a missing constant' => 'class E < Nope; end',
    'an error' => "class E < Minitest::Test; def test_a = pass; end\nraise 'load'",
    'an exit' => "class E < Minitest::Test; def test_a = pass; end\nexit 3",
    'an exit without a failure' => "class E < Minitest::Test; def test_a = pass; end\nexit",
    'an abort' => "class E < Minitest::Test; def test_a = pass; end\nabort 'no'",
    'output' => "class A < Minitest::Test; def test_a = puts('out'); def test_b = warn('err'); end\nputs 'load'",
    'blocks for the end' => "2.times { |i| Minitest.after_run { puts i } }\nat_exit { puts 'mine' }\n" \
                            'class A < Minitest::Test; def test_a = flunk; end',
    'tests of its superclass' => "class A < Minitest::Test; def test_a = flunk; end\n" \
                                 'class B < A; def test_b = pass; end',
    'autorun twice' => "class A < Minitest::Test; def test_a = pass; end\nMinitest.autorun",
    'an error of a helper' => "def helper = raise('deep')\nclass A < Minitest::Test; def test_a = helper; end"
  }.each do |name, code|
    define_method("test_a_file_with #{name}") { assert_same_file("require 'minitest/autorun'\n#{code}\n") }
  end

  PLUGIN = <<~RUBY
    class Lines < Minitest::StatisticsReporter
      def record(result) = (super; io.puts("\#{result.class_name}#\#{result.name} \#{result.result_code}"))
      def report = (super; io.puts([count, assertions, failures, errors, skips].inspect))
    end
    module Minitest
      def self.plugin_lines_init(options) = reporter << Lines.new(options[:io], options)
      def self.plugin_lines_options(opts, _) = opts.on('--lines', 'one line for each')
    end
    Minitest.extensions << 'lines'
  RUBY

  def test_a_plugin_with_a_reporter
    assert_same_file(GOOD + PLUGIN)
    assert_same_file(GOOD + PLUGIN, '--help', terminal: true)
    assert_same_file(GOOD + PLUGIN, '--lines --seed 1')
  end

  SUITE = {
    'test/a_test.rb' => GOOD,
    'test/sub/b_test.rb' => <<~RUBY,
      require 'minitest/autorun'
      class SubTest < Minitest::Test
        def test_one
          assert true
        end

        def test_two
          flunk
        end
      end
    RUBY
    'Rakefile' => <<~RUBY
      require 'rake/testtask'
      Rake::TestTask.new { |task| task.libs << 'test'; task.pattern = 'test/**/*_test.rb'; task.warning = false }
      require 'minitest/test_task'
      Minitest::TestTask.create(:sub) { |task| task.test_globs = ['test/sub/*_test.rb']; task.warning = false }
    RUBY
  }.freeze

  <<~ARGUMENTS.each_line(chomp: true) do |args|
    test TESTOPTS=--seed=1
    test 'TESTOPTS=--seed=1 -v'
    test TEST=test/a_test.rb TESTOPTS=--seed=1
    sub SEED=1
    sub N=/one/ SEED=1
    sub X=/two/ SEED=1
    sub A=-v SEED=1
    sub:cmd
    sub:slow SEED=1
    -T
  ARGUMENTS
    define_method("test_rake #{args}") { assert_same_as_upstream("rake #{args}", SUITE) }
  end

  <<~ARGUMENTS.each_line(chomp: true) do |args|
    test
    test/a_test.rb
    test/sub
    test/a_test.rb test/sub
    test/sub/b_test.rb:7
    test/sub/b_test.rb:2-4
    test/sub/b_test.rb:7,2
    test/none_test.rb
    'test/**/*_test.rb'
    nope
    -v
    -d -v
    -a -q
    -w
    --wat
    -n /one/
    -n zzz
    -e /two/
    -x /two/
    -I lib test
    --no-plugins
  ARGUMENTS
    define_method("test_minitest #{args}") do
      skip 'Minitest 5 has no executable' if LEGACY

      assert_same_as_upstream("minitest #{args}", SUITE, env: { 'SEED' => '1' })
    end
  end
end
