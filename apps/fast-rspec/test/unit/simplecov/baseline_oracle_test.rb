# frozen_string_literal: true

require 'test_helper'
require_relative 'support/project'

# Pinned to simplecov 52a8754 (v1.3.2). Upstream Baseline#tighten builds every merged floor with
# Floor.new(percent: [floor.percent, current.percent].max, missed: [floor.missed, current.missed].compact.min),
# and ratchet_entry prunes a file absent from `current`. A filtered file is absent from the report's
# files, so it is pruned; a criterion that is still measured must be rewrapped even when unchanged.
class SimpleCovBaselineOracleTest < Minitest::Test
  include CoverageProject

  def test_baseline_ratchet_matches_upstream_for_filtered_files_and_nil_missed
    in_project do |run|
      script = <<~RUBY
        require 'simplecov'
        floor = SimpleCov::Baseline::Floor
        baseline = SimpleCov::Baseline.new(
          'kept.rb' => { line: floor.new(percent: 80, missed: nil), branch: floor.new(percent: 50, missed: 2) },
          'filtered.rb' => { line: floor.new(percent: 100, missed: 0) }
        )
        current = {
          'kept.rb' => { line: { percent: 90, missed: 1 }, branch: { percent: 60, missed: 2 } }
        }
        result = baseline.ratchet(current)
        kept = result.baseline.entry_for('kept.rb')
        puts [result.pruned.sort, kept[:line].missed.inspect, kept[:branch].percent,
              result.baseline.entry_for('filtered.rb').inspect].inspect
      RUBY

      assert_equal '[["filtered.rb"], "nil", 60, "nil"]', run.call(script).out.strip
    end
  end
end
