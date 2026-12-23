# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/rspec/support'
require 'fast_rspec/rspec/support/differ'

class RSpecDifferTest < Minitest::Test
  def test_changes_are_shown_with_context
    expected = %w[a b c d e f g h].join("\n")
    actual = %w[a b c d X f g h].join("\n")

    assert_equal "\n@@ -2,7 +2,7 @@\n b\n c\n d\n-e\n+X\n f\n g\n h\n", diff(actual, expected)
  end

  def test_distant_changes_get_hunks_of_their_own
    lines = (1..30).map(&:to_s)
    changed = lines.dup
    changed[2] = 'x'
    changed[25] = 'y'

    assert_equal 2, diff(changed.join("\n"), lines.join("\n")).scan(/^@@/).size
  end

  def test_equal_texts_have_no_diff
    assert_equal '', diff("a\nb", "a\nb").strip
  end

  def test_objects_are_diffed_by_their_inspection
    assert_equal "\n@@ -1 +1 @@\n-[String]\n+[Object]\n", diff([Object], [String])
  end

  def test_hashes_are_listed_by_key
    assert_includes diff({ a: 1, b: 2 }, { a: 1, b: 3 }), "-:b => 3,\n+:b => 2,"
  end

  # Upstream sorts keys by a text that names their class first, and symbols by themselves.
  def test_hashes_with_mixed_keys_are_listed_in_upstreams_order
    { { 'b' => 1, 3 => 2, a: 3, nil => 4 } => '"b", 3, nil, :a', { 'name2' => 1, 'name' => 2 } => '"name", "name2"',
      { '10' => 1, 9 => 2, 10 => 3 } => '"10", 10, 9', { 'a!' => 1, 'a b' => 2, 'a' => 3 } => '"a b", "a!", "a"',
      { Time.utc(2000) => 1, 'x' => 2, [1] => 3 } => '"x", 2000-01-01 00:00:00.000000000 +0000, [1]' }
      .each { |hash, order| assert_equal order, diff({}, hash).scan(/^-(.*) => /).join(', ') }
  end

  def test_keys_that_look_the_same_are_all_listed
    keys = Array.new(2) { Object.new.tap { |key| def key.inspect = 'same' } }

    assert_equal 2, diff({}, keys.to_h { |key| [key, 1] }).scan('-same => 1,').size
  end

  def test_colors
    differ = RSpec::Support::Differ.new(color: true)

    assert_includes differ.diff("a\nb\n", "a\nc\n"), "\e[31m-c\n\e[0m"
  end

  # Applying a diff to one text must give the other, however repetitive they are.
  def test_random_texts_can_be_patched
    random = Random.new(42)
    200.times do
      old, new = Array.new(2) { Array.new(random.rand(1..40)) { %w[a b c].sample(random: random) } }

      assert_equal new, patch(old, diff(new.join("\n"), old.join("\n")))
    end
  end

  private

  def diff(actual, expected) = RSpec::Support::Differ.new.diff(actual, expected)

  def patch(old, diff)
    offset = 0
    diff.split(/^@@ -/).drop(1).each_with_object(old.dup) do |hunk, lines|
      header, *body = hunk.lines(chomp: true)
      removed = body.grep_v(/^\+/).map { |line| line[1..] }
      added = body.grep_v(/^-/).map { |line| line[1..] }
      lines[header.to_i - 1 + offset, removed.size] = added
      offset += added.size - removed.size
    end
  end
end
