# frozen_string_literal: true

require 'test_helper'
require_relative 'support/command'

class RSpecCoreFileSelectionTest < Minitest::Test
  include RSpecCore::Command

  # As many ids as a bisect passes: each example is looked up, not compared with all of them.
  def test_thousands_of_ids
    spec = "RSpec.describe('g') { 4000.times { |i| it(\"e\#{i}\") {} } }"
    ids = (1..4000).step(2).map { |i| "1:#{i}" }.join(',')

    assert_includes run_spec(spec, "a_spec.rb[#{ids}]").out, "\n2000 examples, 0 failures"
  end

  def test_other_filters_apply_to_files_without_a_selection
    with_specs('a_spec.rb' => "RSpec.describe('a') { it('x') {}; it('y') {} }",
               'b_spec.rb' => "RSpec.describe('b') { it('x') {}; it('y', :tagged) {} }") do |dir|
      assert_includes rspec(dir, '-fd', 'a_spec.rb[1:1]', 'b_spec.rb').out, "a\n  x\n\nb\n  x\n  y\n"
      assert_includes rspec(dir, '-fd', 'a_spec.rb[1:1]', 'b_spec.rb', '-t', 'tagged').out, "a\n  x\n\nb\n  y\n"
    end
  end
end
