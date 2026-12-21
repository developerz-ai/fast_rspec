# frozen_string_literal: true

require 'test_helper'
require_relative 'support/runs'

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
end
