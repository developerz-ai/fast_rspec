# frozen_string_literal: true

require 'test_helper'

class HooksTest < Minitest::Test
  Hooks = FastRspec::Runner::Hooks

  # `before_fork` got only the number of workers before version 1.1.
  def test_a_hook_takes_as_many_arguments_as_it_likes
    heard = []
    hooks = [->(workers) { heard << [workers] }, ->(*all) { heard << all }, heard.method(:push), -> { heard << :none },
             proc { |workers| heard << workers }]
    hooks.each_with_index { |hook, index| Hooks.on(:worker_lost, :"hooks_test#{index}", &hook) }
    Hooks.run(:worker_lost, 2, 1.5)

    assert_equal [[2], [2, 1.5], 2, 1.5, :none, 2], heard
  ensure
    hooks.each_index { |index| Hooks.off(:worker_lost, :"hooks_test#{index}") }
  end
end
