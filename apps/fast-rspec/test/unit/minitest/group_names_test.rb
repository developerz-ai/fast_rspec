# frozen_string_literal: true

require 'test_helper'
require_relative 'support/runs'

# The name of a group may be any text, even one that looks like a constant.
class MinitestGroupNamesTest < Minitest::Test
  include MinitestRuns::Assertions

  # `describe DB` names the groups in it `DB::…`. On Sequel, DB is an object.
  NAMES = ['DB::#create_table', 'DB', 'Later::Thing', 'Later::Thing::#go', 'Object::', '::', '', "NUL\0", "a\nb"].freeze

  def test_a_group_is_not_looked_up_as_a_constant
    run = MinitestRuns.suite(<<~RUBY, workers: 2)
      DB = Object.new
      File.write('thing.rb', "module Later; Thing = 1; end; puts 'LOADED'")
      module Later; autoload :Thing, './thing.rb'; end
      #{NAMES}.each { |name| describe(name) { it('works') { pass } } }
      class Other < Minitest::Test; def test_it = sleep(0.05); end
    RUBY

    assert_passed run
    assert_equal '10 runs, 9 assertions, 0 failures, 0 errors, 0 skips', run.totals
    refute_includes run.out, 'LOADED'
  end
end
