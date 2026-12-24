# frozen_string_literal: true

require 'test_helper'
require 'minitest/mock'
require 'fast_rspec/batteries/simplecov/namespace'

class SimpleCovCombineTest < Minitest::Test
  CONDITION = '[:if, %d, 3, 4, 7, 7]'
  ARM = '[:then, %d, 4, 6, 4, 7]'
  OTHER_ARM = '[:else, %d, 6, 6, 6, 7]'

  def test_adds_up_any_number_of_results
    combined = combine({ 'lines' => [1, nil, 0] }, { 'lines' => [2, nil, 0, nil] }, { 'lines' => [nil, 1] })

    assert_equal({ 'lines' => [3, 1, 0, nil] }, combined)
  end

  # Another process may number the conditions in another way, and only what comes from JSON is text.
  def test_a_branch_is_told_by_its_place
    combined = combine(branches(0, ARM => 1), branches(5, ARM => 2, OTHER_ARM => 1),
                       { 'branches' => { [:if, 9, 3, 4, 7, 7] => { [:then, 10, 4, 6, 4, 7] => 4 } } })

    assert_equal branches(0, ARM => 7).then { |modes|
      modes['branches'].each_value { |arms| arms[format(OTHER_ARM, 7)] = 1 }
      modes
    }, combined
  end

  def test_a_method_is_told_by_its_place
    combined = combine({ 'methods' => { '["A", :a, 1, 2, 3, 5]' => 1 } },
                       { 'methods' => { '["B", :b, 1, 2, 3, 5]' => 2 } },
                       { 'methods' => { '["A", :a, 1, 2, 3, 5]' => 3, '["A", :c, 4, 2, 4, 5]' => 0 } })

    assert_equal({ 'methods' => { '["A", :a, 1, 2, 3, 5]' => 6, '["A", :c, 4, 2, 4, 5]' => 0 } }, combined)
  end

  def test_leaves_the_results_as_they_were
    results = Array.new(3) { { 'lines' => [1].freeze, **branches(0, ARM => 1) } }
    before = Marshal.load(Marshal.dump(results))
    combine(*results)

    assert_equal before, results
  end

  # Reading the keys takes longer than all the rest, and every result of a large app has the same hundred
  # thousand.
  def test_reads_a_key_once_however_many_results_have_it
    keys = []
    read = SimpleCov::SourceFile::KeyParser.method(:parse_branch).unbind.bind(SimpleCov::SourceFile::KeyParser)
    SimpleCov::SourceFile::KeyParser.stub(:parse_branch, ->(key) { (keys << key) && read.call(key) }) do
      combine(*Array.new(20) { branches(1234, ARM => 1) })
    end

    assert_equal 1, keys.count(format(CONDITION, 1234))
    assert_equal 1, keys.count(format(ARM, 1235))
  end

  private

  def combine(*files)
    SimpleCov::Combine::ResultsCombiner.combine(*files.map { |modes| { 'a.rb' => modes } }).fetch('a.rb')
  end

  def branches(id, arms)
    numbered = arms.each_with_index.to_h { |(arm, hits), index| [format(arm, id + 1 + index), hits] }
    { 'branches' => { format(CONDITION, id) => numbered } }
  end
end
