# frozen_string_literal: true

require 'socket'
require 'test_helper'
require_relative 'support/pools'

class WireTest < Minitest::Test
  Wire = FastRspec::Runner::Wire

  # A Ctrl-C may come in the middle of handing out units.
  def test_a_signal_handler_gets_a_word_through_while_units_are_handed_out
    skip unless PoolFixtures::FORK

    received = with_wire do |wire|
      previous = trap('USR2') { wire.send_word(Wire::INTERRUPT) }
      parent = Process.pid
      signals = fork { 200.times { Process.kill('USR2', parent) && sleep(0.001) } && exit!(true) }
      units = [1] * 50
      wire.send_indexes(units) until Process.wait(signals, Process::WNOHANG)
      trap('USR2', previous)
    end

    assert_equal [1, Wire::INTERRUPT], received.uniq.sort
  end

  def test_the_last_word_is_found_behind_units_that_wait
    skip unless PoolFixtures::FORK

    reader, parent = UNIXSocket.pair.map { |socket| Wire.new(socket) }
    parent.send_indexes([1, 2])

    assert_nil reader.word(0)
    parent.send_word(Wire::LEAVE)

    assert_equal [Wire::LEAVE, 1], [reader.word(1), reader.read_index]
  end

  private

  # Everything that came out at the other end.
  def with_wire
    reader, writer = UNIXSocket.pair.map { |socket| Wire.new(socket) }
    received = []
    reading = Thread.new do
      while (index = reader.read_index)
        received << index
      end
    end
    yield writer
    writer.close
    reading.join
    received
  end
end
