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
