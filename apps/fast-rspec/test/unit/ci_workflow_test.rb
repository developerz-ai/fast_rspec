# frozen_string_literal: true

require 'test_helper'
require 'yaml'

# A part missing from the matrix would be a part of the suite that nobody runs, on a green check.
class CIWorkflowTest < Minitest::Test
  WORKFLOW = File.expand_path('../../../../.github/workflows/ci.yml', __dir__).freeze

  # Those of the unit tests and of the oracles come from bin/changed: changed_test.rb.
  def test_the_parts_of_the_command_line_suite_add_up
    legs = YAML.load_file(WORKFLOW).dig('jobs', 'command-line', 'strategy', 'matrix', 'include')
    parts = legs.filter_map { |leg| leg['part'] }

    assert_equal (1..parts.size).map { |number| "#{number}/#{parts.size}" }, parts
  end
end
