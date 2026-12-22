# frozen_string_literal: true

require 'test_helper'
require_relative 'support/command'

# Suites stub methods of Ruby itself. Our own code goes on using them in the middle of the example,
# loads parts of itself then, and reports in the end.
class RSpecCoreStubbedCoreTest < Minitest::Test
  include RSpecCore::Command

  # What a suite may have each method return.
  STUBS = {
    'Thread.current' => '{ user: 1 }', 'Thread.new' => 'nil', 'Time.now' => 'Time.at(0)',
    'Process.clock_gettime' => '0', 'Process.pid' => '1', 'Process.fork' => '1', 'File.path' => "'x'",
    'File.read' => "'x'", 'File.binread' => "'x'", 'File.open' => 'nil', 'File.dirname' => "'x'",
    'File.expand_path' => "'/x'", 'File.exist?' => 'true', 'File.file?' => 'false', 'File.join' => "'x'",
    'File.writable?' => 'false', 'Dir.pwd' => "'/x'", 'Dir.glob' => '[]', 'Dir.exist?' => 'false', 'IO.read' => "'x'",
    'IO.pipe' => 'nil', 'IO.select' => 'nil', 'Kernel.require' => 'true', 'Kernel.warn' => 'nil', 'Kernel.rand' => '0',
    'Kernel.exit' => 'nil', 'Kernel.format' => "'x'", 'ENV.[]' => 'nil', 'ENV.fetch' => "'x'", 'ENV.key?' => 'true',
    'Marshal.load' => 'nil', 'Marshal.dump' => "''", 'GC.start' => 'nil', 'GC.stat' => '{}', 'Hash.new' => 'nil',
    'Array.new' => 'nil', 'String.new' => 'nil', 'Struct.new' => 'nil', 'Set.new' => 'nil', 'Mutex.new' => 'nil',
    'Queue.new' => 'nil', 'Random.rand' => '0', 'Random.new_seed' => '0', 'Regexp.escape' => "'x'",
    'ObjectSpace.each_object' => '0', 'Signal.trap' => 'nil', 'Warning.warn' => 'nil', '$stdout.write' => '1',
    '$stdout.puts' => 'nil', '$stderr.puts' => 'nil', 'StringIO.new' => 'nil', 'Rational.name' => "'x'"
  }.reject { |method, _| method == 'Array.new' && RUBY_ENGINE == 'truffleruby' }.freeze # its own `map` calls it

  SPEC = <<~RUBY.freeze
    # As Bundler has it. Else RubyGems asks File.path about each file it loads, and upstream fails too.
    Gem.discover_gems_on_require = false

    stubs = { #{STUBS.map { |method, value| "#{method.inspect} => -> { #{value} }" }.join(', ')} }
    stubs.each do |method, value|
      receiver, _, name = method.rpartition('.')
      RSpec.describe(method, exclusive: true) do # which only threads need
        before { allow(eval(receiver)).to receive(name).and_return(value.call) }

        it('passes') { expect(1).to eq 1 }
        it('fails') { expect { 1 }.to change { 2 } }
        it('differs') { expect("a\nb").to eq "a\nc" }
        it('raises') { raise ArgumentError, 'boom' }
        it('mocks') { expect(double('it')).to receive(:x) }
      end
    end
  RUBY
  EXAMPLES = "  passes\n  fails (FAILED)\n  differs (FAILED)\n  raises (FAILED)\n  mocks (FAILED)\n"
  MESSAGES = ['to have changed, but is still 2', "\n-c\n+b\n", "ArgumentError:\nboom\n",
              '(Double "it").x(*(any args))'].freeze

  { 'alone' => { 'FAST_RSPEC_WORKERS' => '1' }, 'in_forks' => { 'FAST_RSPEC_WORKERS' => '3' },
    'in_threads' => { 'FAST_RSPEC_WORKERS' => '3', 'FAST_RSPEC_POOL' => 'thread' } }.each do |name, env|
    next if name == 'in_forks' && !Process.respond_to?(:fork)

    define_method("test_a_run_survives_whatever_an_example_stubs_#{name}") do
      report = run_spec(SPEC, '-fd', env: env).out

      assert_equal STUBS.keys.to_h { |method| [method, EXAMPLES] }, groups(report)
      assert_equal(MESSAGES.to_h { |message| [message, STUBS.size] },
                   MESSAGES.to_h { |message| [message, report.gsub(/^ +/, '').scan(message).size] })
      assert_includes report, "\n#{STUBS.size * 5} examples, #{STUBS.size * 4} failures\n"
    end
  end

  # Such as FakeFS puts in its place. The report reads the file of the example all the same.
  def test_a_failure_is_shown_with_its_line_while_file_is_something_else
    report = run_spec(<<~RUBY).out
      empty = Class.new(File) do
        def self.exist?(*) = false
        def self.read(*) = raise(Errno::ENOENT)
        def self.expand_path(*) = raise(Errno::ENOENT)
      end
      RSpec.describe('g') do
        before { stub_const('File', empty) }
        it('fails') { expect { 1 }.to change { 2 } }
      end
    RUBY

    assert_match(/Failure.Error: it\('fails'\) .* change { 2 } }\n +expected result to have changed, but/, report)
  end

  private

  def groups(report)
    report[/.*?^Failures:$/m].gsub(/ - \d+/, '').scan(/^(\S+)\n((?:  .+\n)+)/).to_h
  end
end
