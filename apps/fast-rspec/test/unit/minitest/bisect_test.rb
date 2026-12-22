# frozen_string_literal: true

require 'test_helper'
require_relative 'support/runs'
require 'minitest/bisect'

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

  # Also with the run still connected, as one whose reporter never reports.
  def test_a_call_returns_once_the_client_has_handled_it
    heard = with_server { |call| call.call(:start) }

    assert_equal [:start], heard
  end

  # As a call longer than the socket's buffer does. JRuby's read has to be told to wait.
  def test_a_call_may_arrive_in_pieces
    heard = with_server do |_call, socket|
      body = Marshal.dump([:start])
      [[body.bytesize].pack('Q>'), body[0, 5], body[5..]].each do |piece|
        socket.write(piece)
        sleep 0.1
      end

      assert socket.wait_readable(10)
    end

    assert_equal [:start], heard
  end

  def test_the_server_takes_only_the_reporters_calls_from_its_owner_alone
    heard = with_server do |call|
      assert_equal 0, File.stat(Minitest::Server.path).mode & 0o077
      call.call(:instance_eval, 'client.heard << :eval')
      call.call(:client=, nil)
      call.call(:start)
    end

    assert_equal [:start], heard
  end

  def test_a_command_is_timed_without_a_server
    assert_output(/\Atry: in 0\.\d\d sec\n\z/, '') { Minitest::Bisect.new.time_it('try:', 'echo hidden') }
  end

  private

  # Yields a lambda that makes one call over a connection it leaves open, and that connection; returns
  # what the client heard.
  def with_server
    client = Struct.new(:heard) { def minitest_start = sleep(0.2) && (heard << :start) }.new([])
    Minitest::Server.run(client)
    wire = FastRspec::Runner::Wire.new(UNIXSocket.new(Minitest::Server.path))
    call = lambda do |*message|
      wire.send_message(message)
      wire.read_message
    end
    yield call, wire.io
    client.heard
  ensure
    Minitest::Server.stop
    wire&.close
  end
end
