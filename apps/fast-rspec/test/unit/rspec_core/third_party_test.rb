# frozen_string_literal: true

require 'test_helper'
require_relative 'support/command'
require_relative 'support/pools'

# What gems and tools beside RSpec reach into, each as the one named here does it.
class RSpecCoreThirdPartyTest < Minitest::Test
  include RSpecCore::Command
  include RSpecCore::Pools

  GROUPS = "4.times { |i| RSpec.describe(\"g\#{i}\") { it('a') { sleep 0.02 } } }"
  # Plenty of projects have a formatter of their own like this.
  def test_formatters_derived_from_the_documentation_formatter
    spec = <<~RUBY
      require 'rspec/core/formatters/documentation_formatter'
      class Ticks < RSpec::Core::Formatters::DocumentationFormatter
        RSpec::Core::Formatters.register self
        def example_failed(failure) = output.puts("\#{current_indentation}\#{next_failure_index}. \#{failure.example.description}")
        def passed_output(example) = "\#{current_indentation}ok \#{example.description}"
        def pending_output(example, message) = super.upcase
      end
      RSpec.describe('g') { it('a') {}; it('b') { raise 'x' }; it('c') }
    RUBY

    assert_includes run_spec(spec, '-r', './a_spec', '-f', 'Ticks').out, <<~TEXT
      g
        ok a
        1. b
        C (PENDING: NOT YET IMPLEMENTED)
    TEXT
  end

  def test_the_number_of_errors_outside_of_examples_is_where_upstream_has_it
    spec = <<~RUBY
      at_exit { puts "outside: \#{RSpec.configuration.reporter.instance_variable_get(:@non_example_exception_count)}" }
      RSpec.describe('g') { after(:context) { raise 'x' }; it('a') {} }
    RUBY

    assert_includes run_spec(spec).out, "\noutside: 1\n"
  end

  # Word for word, leading space included, as tools filter what upstream prints.
  def test_a_formatter_from_before_rspec_3_is_told_so
    spec = <<~RUBY
      class Old
        def initialize(output) = @output = output
      end
      RSpec.describe('g') { it('a') {} }
    RUBY

    assert_match(/^ The Old formatter uses the deprecated formatter interface not supported directly by RSpec 3\.  To /,
                 run_spec(spec, '-r', './a_spec', '-f', 'Old').then { |run| run.out + run.err })
  end

  def test_messages_that_super_diff_builds_itself
    spec = <<~RUBY
      require 'rspec/expectations'
      RSpec::Matchers::BuiltIn::RespondTo.prepend(Module.new do
        def failure_message = "missing \#{@failing_method_names} of \#{@names}, \#{@expected_arity} \#{@expected_keywords} " \
                              "\#{@unlimited_arguments} \#{@arbitrary_keywords}"
      end)
      RSpec::Matchers::MultiMatcherDiff.singleton_class.prepend(Module.new do
        def for_many_matchers(matchers) = new(matchers.map { |m| [m.expected, diff_label_for(m), m.actual] })
      end)
      RSpec.describe('g') do
        it('a') { expect(1).to respond_to(:extend, :b).with_unlimited_arguments }
        it('b') { expect("1\n").to eq("2\n").or eq("3\n") }
      end
    RUBY
    out = run_spec(spec).out

    assert_includes out, 'missing [:b] of [:extend, :b],  [] true false'
    assert_includes out, 'Diff for (eq "2\n"):'
  end

  # omniauth's specs, to see what the examples its macros define come to.
  def test_groups_built_apart_from_the_suite
    spec = <<~RUBY
      RSpec.describe('g') do
        it('a') do
          group = RSpec::Core::ExampleGroup.subclass(RSpec::Core::ExampleGroup, 'apart', [], []) { it('b') { raise 'x' } }
          expect([group.run, group.examples.first.execution_result.status]).to eq [false, :failed]
        end
      end
    RUBY

    assert_includes run_spec(spec).out, '1 example, 0 failures'
  end

  # capybara-screenshot
  def test_extra_content_for_a_failure_in_the_html_report
    spec = <<~RUBY
      require 'rspec/core/formatters/html_formatter'
      class Pictures < RSpec::Core::Formatters::HtmlFormatter
        RSpec::Core::Formatters.register self
        def extra_failure_content(failure) = "\#{super}<img alt='\#{@failed_examples.last.description}'>"
      end
      RSpec.describe('g') { it('shown') { raise 'x' } }
    RUBY

    assert_match %r{<code>.*</code></pre><img alt='shown'>}m, run_spec(spec, '-r', './a_spec', '-f', 'Pictures').out
  end

  # test-prof's let_it_be
  def test_a_group_instance_says_in_a_string_what_it_was_made_for
    spec = <<~RUBY
      RSpec.describe('g') do
        before(:context) { puts @__inspect_output.include?('(:context)') }
        it('named') { puts @__inspect_output.include?('(:context)'), inspect }
        it { puts inspect }
      end
    RUBY

    assert_includes run_spec(spec).out, <<~TEXT
      true
      false
      #<RSpec::ExampleGroups::G "named" (./a_spec.rb:3)>
    TEXT
    assert_includes run_spec(spec).out, '#<RSpec::ExampleGroups::G "example at ./a_spec.rb:4">'
  end

  # super_diff
  def test_methods_that_print_a_failure_can_be_replaced
    spec = <<~RUBY
      RSpec::Core::Formatters::ExceptionPresenter.prepend(Module.new do
        def colorized_message_lines(colorizer) = [colorizer.wrap('replaced', message_color)]
      end)
      RSpec::Matchers::BuiltIn::BePredicate.prepend(Module.new do
        def failure_message = "private: \#{private_predicate?}"
      end)
      RSpec.describe('g') do
        it('a') { raise 'x' }
        it('b') do
          expect(RSpec::Matchers::BuiltIn::BePredicate.new(:be_hidden).tap { |m| m.matches?(Class.new { private def hidden? = 1 }.new) }
            .failure_message).to eq 'private: true'
        end
      end
    RUBY
    result = run_spec(spec, '--force-color')

    assert_includes result.out, "\e[31mreplaced\e[0m"
    assert_includes result.out, '2 examples, 1 failure'
  end

  # Buildkite's collector adds the formatter that uploads what its hooks have collected.
  def test_a_formatter_added_before_the_suite_hears_about_the_examples_of_its_process
    spec = <<~RUBY
      class Uploader
        RSpec::Core::Formatters.register self, :example_passed, :dump_summary
        def initialize(_output) = @seen = []
        def example_passed(notification) = @seen << notification.example.description
        def dump_summary(summary) = File.write('sent', "\#{@seen.size} \#{summary.example_count}\\n", mode: 'a')
      end
      RSpec.configure { |c| c.before(:suite) { c.add_formatter Uploader } }
      #{GROUPS}
    RUBY
    POOLS.each do |pool|
      with_specs('a_spec.rb' => spec) do |dir|
        rspec(dir, 'a_spec.rb', env: workers(pool))
        sent = File.readlines(File.join(dir, 'sent')).map { |line| line.split.map(&:to_i) }

        assert_equal [4, 4], sent.transpose.map(&:sum), pool
      end
    end
  end

  # As upstream, whose reporter starts before the hooks run.
  def test_a_formatter_added_before_the_suite_has_missed_the_start
    spec = <<~RUBY
      class Late
        RSpec::Core::Formatters.register self, :start, :example_started, :stop
        def initialize(_output) = nil
        %i[start example_started stop].each { |event| define_method(event) { |_| File.write('heard', "\#{event}\n", mode: 'a') } }
      end
      RSpec.configure { |c| c.before(:suite) { c.add_formatter Late } }
      #{GROUPS}
    RUBY
    [{}, *POOLS.map { |pool| workers(pool) }].each do |env|
      with_specs('a_spec.rb' => spec) do |dir|
        rspec(dir, 'a_spec.rb', env: env)

        assert_equal %w[example_started stop], File.readlines(File.join(dir, 'heard'), chomp: true).uniq.sort
      end
    end
  end

  # Suites do this in an `after` hook, once going on makes no sense.
  def test_a_suite_that_wants_to_quit_stops_in_parallel_too
    skip unless POOLS.include?('fork')

    spec = <<~RUBY
      8.times { |i| RSpec.describe("g\#{i}") { it('a') { RSpec.world.wants_to_quit = true if i == 1 }; it('b') {} } }
    RUBY
    serial = run_spec(spec)
    parallel = run_spec(spec, env: workers('fork'))

    assert_equal [1, 1], [serial.status, parallel.status]
    assert_includes serial.out, '3 examples, 0 failures'
    assert_includes parallel.out, '3 examples, 0 failures'
  end

  # Each worker would report its part as if it were everything.
  def test_tools_that_measure_keep_the_suite_in_one_process
    tools = { "module TestProf; end\n" => { 'EVENT_PROF' => 'x' },
              "module Knapsack; end\n" => { 'KNAPSACK_GENERATE_REPORT' => 'true' } }
    hook = "RSpec.configure { |c| c.after(:suite) { File.write('ends', \"x\\n\", mode: 'a') } }\n"
    tools.each do |tool, env|
      [[env, 1], [{}, 3]].each do |variables, processes|
        skip unless POOLS.include?('fork')

        with_specs('a_spec.rb' => tool + hook + GROUPS) do |dir|
          rspec(dir, 'a_spec.rb', env: workers('fork').merge(variables))

          assert_equal processes, File.readlines(File.join(dir, 'ends')).size, "#{tool} #{variables}"
        end
      end
    end
  end

  # Knapsack Pro's queue mode calls it when it starts, in place of `announce_filters`.
  def test_the_check_for_only_failures_can_be_called_by_name
    spec = "puts RSpec.world.send(:fail_if_config_and_cli_options_invalid).inspect\n#{GROUPS}"

    assert_match(/\Anil$/, run_spec(spec).out)
  end

  # Its `rspec-queue` has a runner of its own, options for it, and runs an example again if that failed.
  QUEUE = <<~'RUBY'
    require 'rspec/core'
    RSpec::Core::Parser.prepend(Module.new do
      private

      def parser(options) = super.tap { |parser| parser.on('--queue URL') { |url| puts "queue: #{url}" } }
    end)
    RSpec::Core::Example.prepend(Module.new do
      private

      def start(*)
        @metadata[:execution_result] = RSpec::Core::Example::ExecutionResult.new
        super
      end
    end)
    exit RSpec::Core::Runner.run(%w[--queue list.txt a_spec.rb])
  RUBY

  def test_ci_queue_finds_the_private_methods_that_it_extends
    files = { 'queue.rb' => QUEUE, 'a_spec.rb' => "RSpec.describe('g') { it('a') {}; it('b') { skip } }" }
    out, = with_specs(files) do |dir|
      RubyCommand.capture(ENVIRONMENT, "-I#{ROOT}/lib/compat", "-I#{ROOT}/lib", 'queue.rb', chdir: dir)
    end

    assert_match(/\Aqueue: list.txt\n\.\*\n/, out)
    assert_includes out, "2 examples, 0 failures, 1 pending\n"
  end
end
