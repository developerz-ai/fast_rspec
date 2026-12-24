# frozen_string_literal: true

require 'open3'
require 'test_helper'

class ClockTest < Minitest::Test
  Clock = FastRspec::Clock

  # Whatever a test or a library has done to the methods, before we were loaded or since.
  CHANGES = <<~RUBY
    def Process.clock_gettime(*) = 1000.0
    module Kernel
      def sleep(*) = raise('counted')
      def self.sleep(*) = raise('counted')
    end
  RUBY

  def test_it_goes_on_while_a_test_has_stopped_the_clock
    passed = Process.stub(:clock_gettime, 1000.0) do
      before = Clock.now
      Clock.sleep(0.02)
      Clock.now - before
    end

    assert_operator passed, :>=, 0.02
  end

  def test_it_may_be_loaded_after_what_changes_the_clock
    code = "require 'fast_rspec/clock'; puts FastRspec::Clock.now == 1000.0"
    out, err, = Open3.capture3(RbConfig.ruby, '-W0', "-I#{File.expand_path('../../lib', __dir__)}", '-e',
                               "def Process.clock_gettime(*) = 1000.0; #{code}")

    assert_equal ["false\n", ''], [out, err]
  end

  def test_nor_does_a_change_of_sleep_reach_it
    code = "require 'fast_rspec/clock'; #{CHANGES}; FastRspec::Clock.sleep(0.01); puts 'slept'"
    out, err, = Open3.capture3(RbConfig.ruby, '-W0', "-I#{File.expand_path('../../lib', __dir__)}", '-e', code)

    assert_equal ["slept\n", ''], [out, err]
  end
end
