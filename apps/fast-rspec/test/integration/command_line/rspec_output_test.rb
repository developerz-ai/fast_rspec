# frozen_string_literal: true

require_relative 'helper'

# What a run prints about examples that fail, and about code around them that does.
class RSpecOutputTest < Minitest::Test
  include CommandLineHelper

  SPECS = Dir["#{__dir__}/specs/*.rb"].to_h { |path| [File.basename(path, '.rb').tr('_', ' '), File.read(path)] }.freeze
  FORMATS = ['', '-f d --force-color', '-f j', '-f h', '-f f'].freeze

  # Every formatter words failures itself, and color goes through each differ and presenter.
  SPECS.each do |name, spec|
    FORMATS.each do |args|
      define_method("test_#{name} #{args}") { assert_same_as_upstream("rspec #{args}", { 'spec/a_spec.rb' => spec }) }
    end
  end

  SMALL = <<~RUBY
    RSpec.describe('s') { it('a') {}; it('b') {} }
    RSpec.describe('t') { it('c') {}; it('d') { raise 'd' } }
    RSpec.describe('u') { it('e') {} }
  RUBY

  {
    'pending without output' => ['c.pending_failure_output = :skip', 'pending examples'],
    'pending without backtraces' => ['c.pending_failure_output = :no_backtrace', 'pending examples'],
    'short lines' => ['c.expect_with(:rspec) { |e| e.max_formatted_output_length = 50 }', 'long lines'],
    'lines without a limit' => ['c.expect_with(:rspec) { |e| e.max_formatted_output_length = nil }', 'long lines'],
    'deprecations that raise' => ['c.raise_errors_for_deprecations!', 'deprecations'],
    'deprecations in a file' => ["c.deprecation_stream = 'deprecations.txt'", 'deprecations'],
    'errors on stdout' => ['c.error_stream = $stdout', 'deprecations'],
    'a limit of failures' => ['c.fail_fast = 2', 'hooks'],
    'the backtraces of causes' => ['c.full_cause_backtrace = true', 'errors'],
    'colors of its own' => ["c.color_mode = :on; c.success_color = :blue; c.pending_color = '35;1'", 'pending examples']
  }.each do |name, (setting, spec)|
    define_method("test_configured_with #{name}") do
      assert_same_as_upstream('rspec', { 'spec/a_spec.rb' => "RSpec.configure { |c| #{setting} }\n#{SPECS[spec]}" })
    end
  end

  {
    'an error before the suite' => "c.before(:suite) { raise 'first' }; c.before(:suite) { raise 'second' }",
    'an error after the suite' => "c.after(:suite) { raise 'first' }; c.after(:suite) { raise 'second' }",
    'errors around every example' => "c.before { raise 'before' }; c.after { raise 'after' }",
    'an error before every group' => "c.before(:context) { raise 'context' }",
    'a random order' => 'c.order = :random; c.seed = 5; Kernel.srand c.seed',
    'formatters' => "c.add_formatter :documentation; c.add_formatter 'json', 'o.json'",
    'a default formatter' => "c.default_formatter = 'doc' if c.files_to_run.one?",
    'no announcements' => 'c.silence_filter_announcements = true; c.filter_run focus: true; ' \
                          'c.run_all_when_everything_filtered = true',
    'its own output' => "c.output_stream = File.open('log.txt', 'w')",
    'its spec left out of backtraces' => 'c.backtrace_exclusion_patterns << /a_spec/',
    'an unknown setting' => 'c.nope = 1'
  }.each do |name, setting|
    define_method("test_configured_with #{name}") do
      files = { 'spec/a_spec.rb' => "RSpec.configure { |c| #{setting} }\n#{SMALL}" }

      assert_same_as_upstream('rspec --error-exit-code 5', files)
      assert_same_as_upstream('rspec -f d -f j -o r.json', files)
    end
  end

  SHARED_DIRECTORY_SPECS = {
    'spec/spec_helper.rb' => <<~RUBY,
      require 'fileutils'
      require 'timeout'
      require 'tmpdir'
      SHARED = Dir.mktmpdir('shared-', Dir.pwd)
      File.write(File.join(SHARED, 'data'), 'x')
      def wait_for(path)
        Timeout.timeout(10) { sleep(0.01) until File.exist?(path) }
      end
      RSpec.configure { |config| config.after(:suite) { FileUtils.rm_rf(SHARED) } }
    RUBY
    'spec/a_slow_spec.rb' => <<~'RUBY',
      require_relative 'spec_helper'
      RSpec.describe('slow') do
        before(:context) do
          File.write('slow-entered', Process.pid)
          wait_for('quick-finished') if ENV['ISSUE_82_FORK']
        end
        8.times do |n|
          it("reads #{n}") do
            sleep 0.3
            expect(File.read(File.join(SHARED, 'data'))).to eq('x')
            FileUtils.touch("read-#{n}")
          end
        end
      end
    RUBY
    'spec/z_quick_spec.rb' => <<~'RUBY'
      require_relative 'spec_helper'
      3.times do |n|
        RSpec.describe("quick #{n}") do
          it('finishes') do
            wait_for('slow-entered')
            File.write('quick-finished', Process.pid) if n == 2
          end
        end
      end
    RUBY
  }.freeze

  def test_upstream_suite_teardown_leaves_prefork_files_until_all_examples_finish
    assert_shared_directory_run(:upstream, 'ISSUE_82_FORK' => nil)
  end

  def test_fork_suite_teardown_leaves_prefork_files_until_all_examples_finish
    skip 'requires fork' unless Process.respond_to?(:fork)

    assert_shared_directory_run(:parallel, 'FAST_RSPEC_WORKERS' => '2', 'FAST_RSPEC_POOL' => 'fork',
                                           'FAST_RSPEC_CONFIRM' => '0', 'ISSUE_82_FORK' => '1')
  end

  # Without `exit` and signals in an example, which end a parallel run in another way:
  # see docs/idea/parity-divergences.md.
  {
    'output' => <<~RUBY,
      puts 'load'
      at_exit { puts 'bye' }
      RSpec.describe('s') do
        before(:context) { puts 'before' }
        after(:context) { puts 'after' }
        it('a') { puts 'out'; warn 'err' }
        it('b') { print 'no newline' }
      end
    RUBY
    'messages to the reporter' => "RSpec.describe('s') { it('a') { RSpec.configuration.reporter.message('hello') } }",
    'the wish to quit' => <<~RUBY,
      RSpec.describe('s') { it('a') {}; it('x') { RSpec.world.wants_to_quit = true }; it('b') {} }
    RUBY
    'an exit that is expected' => "RSpec.describe('s') { it('x') { expect { exit 1 }.to raise_error(SystemExit) } }",
    'the name of another' => <<~RUBY,
      RSpec.describe('s') { it('a') { raise 'x' }; it('a') { raise 'y' }; 3.times { it('loop') { raise 'z' } } }
    RUBY
    'missing shared examples' => "RSpec.describe('s') { it_behaves_like 'nope' }",
    'shared examples defined twice' => <<~RUBY,
      2.times { RSpec.shared_examples('a') {} }
      RSpec.describe('s') { it_behaves_like 'a'; it('x') {} }
    RUBY
    'many deprecations' => <<~'RUBY'
      RSpec.describe('d') { 7.times { |i| it("x#{i}") { RSpec.deprecate('thing', call_site: "f:#{i}") } } }
    RUBY
  }.each do |name, spec|
    define_method("test_an_example_with #{name}") do
      assert_same_as_upstream('rspec', { 'spec/a_spec.rb' => spec })
      assert_same_as_upstream('rspec -f j', { 'spec/a_spec.rb' => spec })
    end
  end

  # The calls and notifications that a formatter of the user's gets, in order.
  FORMATTER = <<~'RUBY'
    class Listener
      EVENTS = %i[start example_group_started example_group_finished example_started example_finished example_passed
                  example_failed example_pending message stop start_dump dump_pending dump_failures deprecation dump_summary
                  seed close deprecation_summary dump_profile].freeze
      RSpec::Core::Formatters.register self, *EVENTS
      def initialize(output) = @output = output
      EVENTS.each do |event|
        define_method(event) do |notification|
          detail = case notification
                   when RSpec::Core::Notifications::GroupNotification then notification.group.description
                   when RSpec::Core::Notifications::ExampleNotification
                     example = notification.example
                     [example.id, example.execution_result.status, example.metadata.keys.sort_by(&:to_s)]
                   when RSpec::Core::Notifications::StartNotification then notification.count
                   when RSpec::Core::Notifications::SummaryNotification
                     [notification.totals_line, notification.examples.map(&:id), notification.failed_examples.size]
                   when RSpec::Core::Notifications::ExamplesNotification then notification.notifications.size
                   when RSpec::Core::Notifications::MessageNotification then notification.message
                   end
          @output.puts "#{event}: #{notification.class} #{detail.inspect}"
        end
      end
    end
  RUBY

  def test_a_formatter_of_the_users
    files = { 'listener.rb' => FORMATTER, 'spec/a_spec.rb' => SPECS['hooks'], 'spec/b_spec.rb' => SMALL }

    assert_same_as_upstream('rspec -r ./listener -f Listener -f p -o progress.txt', files)
  end

  def test_a_formatter_of_rspec2
    formatter = "class Old; def initialize(output) = @output = output; def example_passed(*) = @output.puts('p'); end\n"

    assert_same_as_upstream('rspec -r ./old -f Old', { 'old.rb' => formatter, 'spec/a_spec.rb' => SMALL })
  end

  private

  def assert_shared_directory_run(stack, env)
    in_project(SHARED_DIRECTORY_SPECS) do |project|
      command = %w[rspec --order defined spec/a_slow_spec.rb spec/z_quick_spec.rb]
      status = run_shared_directory_fixture(project, command, { **CLEAN, **STACKS.fetch(stack), **env })
      output = File.read(File.join(project, 'output.log'))

      assert_equal 0, status.exitstatus, "#{stack}: #{output}"
      assert_includes output, '11 examples, 0 failures'
      assert_equal Array.new(8) { |n| "read-#{n}" }, Dir.glob('read-*', base: project)
      pids = %w[slow-entered quick-finished].map { |marker| File.read(File.join(project, marker)) }

      assert_equal(stack == :upstream ? 1 : 2, pids.uniq.size)
      assert_empty Dir.glob('shared-*', base: project)
    end
  end

  # A file instead of pipes lets us reap the CLI even if an orphan worker still has stdout open.
  def run_shared_directory_fixture(project, command, env)
    redirects = { in: File::NULL, out: File.join(project, 'output.log'), err: %i[child out] }
    pid = Process.spawn({ **env, 'HOME' => File.dirname(project) }, *command, chdir: project, pgroup: true, **redirects)
    status = Timeout.timeout(30) { Process.wait2(pid).last }
  ensure
    if pid
      kill_fixture_group(pid)
      Process.wait(pid) unless status
    end
  end

  def kill_fixture_group(pid)
    Process.kill(:KILL, -pid)
  rescue Errno::ESRCH
    nil # a completed run has no processes left in the group
  end
end
