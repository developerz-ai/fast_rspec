# frozen_string_literal: true

require 'test_helper'
require_relative 'support/command'

# What suites do that comes to more than one thread's notice, on the thread pool of every Ruby.
class RSpecCoreThreadsTest < Minitest::Test
  include RSpecCore::Command

  THREADS = { 'FAST_RSPEC_POOL' => 'thread', 'FAST_RSPEC_WORKERS' => '4' }.freeze

  # A hook in the helper stubs for every example, so nothing in the spec files tells.
  STUBBING_HELPER = <<~RUBY
    class Clock
      def self.now = :real
    end
    RSpec.configure do |config|
      config.before do
        stub_const('Sandbox', Module.new)
        allow(Clock).to receive(:now).and_return(self.class.description)
      end
      config.after(:suite) { puts "left: \#{[defined?(Sandbox), Clock.now]}" }
    end
  RUBY

  STUBBED_SPEC = <<~RUBY
    require './helper'
    12.times do |i|
      RSpec.describe("group \#{i}") do
        3.times do |j|
          it("does \#{j}") do
            Sandbox.const_set(:Mine, i)
            sleep 0.005
            expect([Sandbox::Mine, Clock.now]).to eq [i, "group \#{i}"]
          end
        end
      end
    end
  RUBY

  def test_examples_that_all_stub_the_same_constant
    files = { 'helper.rb' => STUBBING_HELPER, 'a_spec.rb' => STUBBED_SPEC }
    run = with_specs(files) { |dir| rspec(dir, 'a_spec.rb', env: THREADS) }

    assert_equal 0, run.status, run.out + run.err
    assert_includes run.out, '36 examples, 0 failures'
    assert_includes run.out, 'left: [nil, :real]'
  end

  REOPENING_SPEC = <<~'RUBY'
    2.times do |i|
      RSpec.describe("group #{i}") do
        it 'sees child processes' do
          puts 'before'
          expect { system('echo child') && puts('own') }.to output("child\nown\n").to_stdout_from_any_process
          expect { system('echo child >&2') }.to output("child\n").to_stderr_from_any_process
          puts "after #{i}"
        end
      end
    end
  RUBY

  def test_what_child_processes_print
    run = run_spec(REOPENING_SPEC, env: THREADS, own_process: true)

    assert_equal 0, run.status, run.out + run.err
    assert_match(/before\nafter 0\n.*before\nafter 1\n.*2 examples, 0 failures/m, run.out)
    refute_match(/child|own/, run.out)
  end

  # Somebody has looked at the metadata of the first already, as the configuration adds to it.
  def test_every_example_keeps_its_own_description
    run = run_spec(<<~'SPEC', '-fd', env: THREADS)
      RSpec.configure { |config| config.define_derived_metadata(:special) { |metadata| metadata[:more] = 1 } }
      2.times { |i| RSpec.describe("group #{i}") { it('first', :special) { sleep 0.01 }; it('second') {}; it('third') {} } }
    SPEC

    assert_equal 0, run.status, run.out + run.err
    assert_equal %w[first second third] * 2, run.out.scan(/^  (\w+)$/).flatten
  end

  # I18n.locale and Time.zone are such settings. Alone, an example runs on the main thread.
  def test_what_loading_sets_for_the_main_thread_only
    run = run_spec(<<~SPEC, env: THREADS, clashes: true)
      Thread.current[:locale] = :de
      2.times { |i| RSpec.describe(i.to_s) { it('a') { sleep 0.02; expect(Thread.current[:locale]).to eq :de } } }
    SPEC

    assert_equal 0, run.status, run.out + run.err
    assert_includes run.out, '2 examples, 0 failures'
    assert_includes run.out + run.err, 'passed alone'
  end

  # Two at the same time would each put back what the other has set, and the default would be gone for good.
  def test_settings_that_are_changed_for_a_while_and_put_back
    changes = { 'configure' => 'Conf.configure { |c| c.zone = VALUE }',
                'variable' => 'Conf.instance_variable_set(:@zone, VALUE)' }
    files = changes.to_h do |name, change|
      ["#{name}_spec.rb", <<~RUBY]
        RSpec.describe('#{name}') do
          around { |example| old = Conf.zone; #{change.sub('VALUE', ':own')}; example.run; #{change.sub('VALUE', 'old')} }
          3.times { |i| it(i) { sleep 0.02; expect(Conf.zone).to eq :own } }
        end
      RUBY
    end
    files['helper.rb'] = 'module Conf; class << self; attr_accessor :zone; def configure = yield(self); end; end'
    files['default_spec.rb'] =
      "RSpec.describe('default') { 3.times { |i| it(i) { sleep 0.02; expect(Conf.zone).to be_nil } } }"
    run = with_specs(files) { |dir| rspec(dir, '-r./helper', *files.keys.grep(/_spec/), env: THREADS) }

    assert_includes run.out, '9 examples, 0 failures', run.err
  end

  def test_fibers_are_part_of_the_example
    run = run_spec(<<~SPEC, env: THREADS)
      require 'webmock/rspec'
      require 'net/http'
      4.times do |i|
        RSpec.describe(i.to_s) do
          let(:account) { Object.new }

          it('a') do
            stub_request(:get, 'http://a.test').to_return(body: i.to_s)
            Fiber.new { allow(account).to receive(:id).and_return(i) }.resume
            pages = Enumerator.new { |found| found << Net::HTTP.get(URI('http://a.test')) }
            sleep 0.02
            expect([account.id, pages.next]).to eq [i, i.to_s]
          end
        end
      end
    SPEC

    assert_equal 0, run.status, run.out + run.err
    assert_includes run.out, '4 examples, 0 failures'
  end
end
