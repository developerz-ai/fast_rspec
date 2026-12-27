# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/watch'
require 'pty' if Process.respond_to?(:fork)

class WatchKeysTest < Minitest::Test
  Keys = FastRspec::Watch::Keys

  def setup
    skip 'as there is no --watch here' unless FastRspec::Impact.obstacle.nil?
  end

  def test_without_a_terminal_there_are_none
    IO.pipe do |reader, writer|
      writer << 'q'
      keys = Keys.new(reader)

      assert_equal [false, nil], [keys.any?, keys.wait(0.001)]
      keys.close
    end
  end

  # Neither waits for Enter nor shows them. Lines still begin on the left, and Ctrl-C is still that.
  def test_a_terminal_gives_one_at_a_time_and_gets_back_its_settings # rubocop:disable Minitest/MultipleAssertions
    PTY.open do |terminal, inside|
      before = settings(inside)
      keys = Keys.new(inside)
      terminal << "ab\r"

      assert_predicate keys, :any?
      assert_equal ['a', 'b', "\r", nil], Array.new(4) { keys.wait(0.05) }
      inside << "x\ny"

      assert_equal "x\r\ny", terminal.readpartial(9)
      assert_includes settings(inside).split, 'isig'
      keys.close

      assert_equal before, settings(inside)
    end
  end

  def test_a_terminal_that_is_gone
    PTY.open do |terminal, inside|
      keys = Keys.new(inside)
      terminal.close

      assert_equal [nil, false], [keys.wait(1), keys.any?]
      keys.close
    end
  end

  private

  def settings(terminal) = IO.popen(%w[stty -a], in: terminal, &:read)
end
