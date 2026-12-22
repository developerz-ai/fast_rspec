# frozen_string_literal: true

require 'test_helper'
require_relative 'support/runs'
require 'minitest/server'

# `minitest --bisect`: our own server and client, without the drb gem upstream needs.
class MinitestBisectTest < Minitest::Test
  ORDER_DEPENDENT = <<~RUBY
    require 'minitest/autorun'
    $state = nil
    class OrderTest < Minitest::Test
      i_suck_and_my_tests_are_order_dependent!
      20.times { |n| define_method(format('test_%02d', n)) { $state = :dirty if n == 7; assert_nil $state if n == 15 } }
    end
  RUBY

  def test_finds_the_tests_that_make_another_fail
    Dir.mktmpdir do |dir|
      Dir.mkdir("#{dir}/test")
      File.write("#{dir}/test/order_test.rb", ORDER_DEPENDENT)
      command = [RbConfig.ruby, *MinitestRuns::LOAD_PATH_FLAGS, File.expand_path('../../../exe/minitest', __dir__),
                 '--bisect', 'test/order_test.rb', '--seed', '1']
      out, = Open3.capture2e(MinitestRuns::UNBUNDLED.merge('FAST_RSPEC_WORKERS' => '1'), *command, chdir: dir)

      assert_includes out, 'Culprit methods: ["OrderTest#test_07", "OrderTest#test_15"]'
    end
  end

  # A run's process can be gone before the server has read what it sent.
  def test_a_sync_returns_once_what_runs_sent_is_heard
    heard = with_server do |send|
      send.call([:start])
      Minitest::Server.sync
    end

    assert_equal [:start], heard
  end

  def test_the_server_takes_only_the_reporters_calls_from_its_owner_alone
    heard = with_server do |send|
      assert_equal 0, File.stat(Minitest::Server.path).mode & 0o077
      send.call([:instance_eval, 'client.heard << :eval'], [:client=, nil], [:start])
      Minitest::Server.sync
    end

    assert_equal [:start], heard
  end

  private

  # Yields a lambda that sends calls over a connection of their own; returns what the client heard.
  def with_server
    client = Struct.new(:heard) { def minitest_start = sleep(0.2) && (heard << :start) }.new([])
    Minitest::Server.run(client)
    yield(lambda do |*calls|
      wire = FastRspec::Runner::Wire.new(UNIXSocket.new(Minitest::Server.path))
      calls.each { |call| wire.send_message(call) }
      wire.close
    end)
    client.heard
  ensure
    Minitest::Server.stop
  end
end
