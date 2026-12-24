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

  # A worker asks when it gets a signal of its own, which may be long after.
  def test_to_have_been_told_to_leave_counts_after_other_words_and_once_it_is_read
    skip unless PoolFixtures::FORK

    reader, parent = UNIXSocket.pair.map { |socket| Wire.new(socket) }
    told = [[Wire::STOP, 0], [Wire::INTERRUPT, 1], [Wire::LEAVE, 0], [nil, 2]].map do |word, reads|
      parent.send_word(word) if word
      reads.times { reader.read_index }
      reader.told_to_leave?(0)
    end

    assert_equal [false, false, true, true], told
  end

  def test_a_parent_that_is_gone_wants_nobody_to_stay
    skip unless PoolFixtures::FORK

    reader, parent = UNIXSocket.pair.map { |socket| Wire.new(socket) }

    refute reader.told_to_leave?(0)
    parent.close

    assert reader.told_to_leave?(0)
  end

  # Then the operating system may give its number to a file of the test's.
  def test_nothing_is_written_to_a_file_that_a_test_opens_in_place_of_the_wire
    socket, = UNIXSocket.pair
    wire = Wire.new(socket)
    number = socket.fileno
    IO.for_fd(number).close
    Tempfile.create('theirs') do |theirs|
      files = [theirs]
      files << theirs.dup until files.last.fileno == number

      assert_raises(Wire::Broken) { wire.send_message([:left]) }
      assert_empty File.read(theirs.path)
    end
  ensure
    socket&.autoclose = false # the number is no longer its own
  end

  # A process that a test has forked can hold the socket open, so that there is no end to be read.
  def test_the_rest_of_a_message_is_waited_for_as_long_as_its_sender_is_there
    reader, sender, rest = beginning_of_a_message
    answers = [
      -> { false }, # it may be slow
      -> { sender.write(rest.slice!(0, 5)) && false },
      -> { sender.write(rest) && true } # with its last breath
    ]
    message = Timeout.timeout(30) { reader.read_message { answers.shift.call } }

    assert_equal ['begun and gone on with', []], [message, answers]
  end

  def test_the_rest_of_a_message_does_not_come_once_its_sender_is_gone
    reader, held_open, = beginning_of_a_message

    assert_nil(Timeout.timeout(30) { reader.read_message { true } })
  ensure
    held_open.close
  end

  # What comes next would be taken for the length of a message, and be a very large number.
  def test_nothing_is_read_after_a_signal_in_the_middle_of_a_message
    reader, sender = UNIXSocket.pair.map { |socket| Wire.new(socket) }
    2.times { sender.send_message([:left]) }
    reader.io.define_singleton_method(:read) { |size| super(size) && raise(SignalException, 'TERM') }

    assert_equal('SIGTERM', assert_raises(SignalException) { reader.read_message }.message)
    assert_nil reader.read_message
  end

  private

  # One end of its wire, the socket at the other, and the rest of the message.
  def beginning_of_a_message
    reader, sender = UNIXSocket.pair
    body = Marshal.dump('begun and gone on with')
    sender.write([body.bytesize].pack('Q>'), body.slice!(0, 10))
    [Wire.new(reader), sender, body]
  end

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
