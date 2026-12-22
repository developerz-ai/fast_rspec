# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/batteries/simplecov/namespace'

class SimpleCovResultAdapterTest < Minitest::Test
  # As in Liquid::Utils: Ruby calls `inspect` to name the class that a module's own methods are in.
  module Wants
    def inspect(value, _depth) = value
    module_function :inspect
  end

  def test_a_module_whose_inspect_wants_arguments_keeps_its_name
    assert_equal 'SimpleCovResultAdapterTest::Wants', name_in_the_result(Wants.singleton_class)
  end

  def test_what_has_no_name_loses_its_address
    assert_equal '#<Class:0x0>', name_in_the_result(Class.new)
    # CRuby cannot say what kind of thing the class belongs to.
    assert_match(/\A#<Class:(0x0|#<Module:0x0>)>\z/,
                 name_in_the_result(Module.new { def self.inspect(_value) = nil }.singleton_class))
  end

  private

  def name_in_the_result(owner)
    result = SimpleCov::ResultAdapter.call('a.rb' => { methods: { [owner, :name, 1, 0, 1, 9] => 1 } })
    result['a.rb']['methods'].keys.first.first
  end
end
