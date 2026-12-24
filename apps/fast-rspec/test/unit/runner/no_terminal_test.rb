# frozen_string_literal: true

require 'test_helper'
require 'open3'
require 'pty' if Process.respond_to?(:fork)
require 'rbconfig'
require 'timeout'
require 'tmpdir'
require_relative '../minitest/support/runs'

# A debugger in a forked worker, which has no terminal to read from.
class NoTerminalTest < Minitest::Test
  NOTICE = /^fast_rspec: no prompt for a debugger here, .* FAST_RSPEC_WORKERS=1\.$/

  # As pry, byebug and debug do it, which are not in every bundle.
  FAKE = <<~RUBY
    module Fake
      def self.start = $stdin.tty? ? raise('a prompt') : puts("read \#{$stdin.gets.inspect}")
    end
  RUBY

  SUITE = <<~RUBY
    require 'minitest/autorun'
    require 'io/console'
    class Asks < Minitest::Test
      def test_whether_there_is_a_terminal = assert_equal([false, false, nil], [$stdin.tty?, STDIN.isatty, $stdin.read(1)])
    end
    class Quiet < Minitest::Test
      def test_it = pass
    end
  RUBY

  def test_debuggers_are_told_by_their_files
    yes = %w[/gems/irb-1.19.0/lib/irb/context.rb /lib/ruby/3.2.0/irb.rb /bundler/gems/debug-0a1b2c/lib/debug/console.rb
             /gems/pry-0.16.1/lib/pry/repl.rb /gems/byebug-13.0.0/lib/byebug/interfaces/local_interface.rb]
    no = %w[/app/spec/debugging_spec.rb /gems/irbtools-1.0/lib/irbtools.rb /gems/tty-prompt-0.23/lib/tty/prompt.rb]

    assert_equal([yes, []], [yes, no].map { |paths| paths.grep(FastRspec::Runner::NoTerminal::DEBUGGER) })
  end

  # Whatever it does without one, it goes on doing.
  def test_whoever_asks_as_a_debugger_is_told_once
    out = on_a_terminal("#{SUITE}#{<<~RUBY}")
      class Stops < Minitest::Test
        def test_it = 2.times { require './pry/fake'; Fake.start }
      end
    RUBY

    assert_equal [1, 2], [out.scan(NOTICE).size, out.scan('read nil').size], out
    assert_includes out, '3 runs, 2 assertions, 0 failures, 0 errors, 0 skips'
  end

  def test_nobody_else_is
    out = on_a_terminal(SUITE)

    refute_match NOTICE, out
    assert_includes out, '2 runs, 2 assertions, 0 failures, 0 errors, 0 skips'
  end

  def test_irb
    out = on_a_terminal("#{SUITE}class Stops < Minitest::Test; def test_it = (binding.irb; pass); end")
    skip 'this Ruby is installed without irb' if out.include?('cannot load such file -- irb')

    assert_equal 1, out.scan(NOTICE).size, out
    assert_includes out, '3 runs, 3 assertions, 0 failures, 0 errors, 0 skips'
  end

  private

  # What the suite, on two workers, prints on a terminal at which nobody types.
  def on_a_terminal(suite)
    skip unless Process.respond_to?(:fork)

    Dir.mktmpdir do |dir|
      Dir.mkdir("#{dir}/pry")
      File.write("#{dir}/pry/fake.rb", FAKE)
      File.write("#{dir}/a_test.rb", suite)
      env = { **MinitestRuns::UNBUNDLED, 'FAST_RSPEC_WORKERS' => '2', 'FAST_RSPEC_POOL' => nil, 'HOME' => dir }
      out, _input, pid = PTY.spawn(env, RbConfig.ruby, *MinitestRuns::LOAD_PATH_FLAGS, 'a_test.rb', chdir: dir)
      Timeout.timeout(60) { read(out, pid) }
    end
  end

  def read(out, pid)
    text = +''
    loop { text << out.readpartial(65_536) }
  rescue EOFError, Errno::EIO # how a terminal ends
    Process.wait(pid)
    text.delete("\r")
  end
end
