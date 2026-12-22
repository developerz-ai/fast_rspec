# frozen_string_literal: true

require 'test_helper'
require 'yaml'

# A part missing from the matrix would be a part of the suite that nobody runs, on a green check.
class CIWorkflowTest < Minitest::Test
  WORKFLOW = File.expand_path('../../../../.github/workflows/ci.yml', __dir__).freeze

  def test_the_parts_of_each_ruby_add_up_to_the_suite
    legs('test').group_by { |leg| leg['ruby'] }.each do |ruby, parts|
      assert_equal parts.size == 1 ? [nil] : whole(parts), parts.map { |leg| leg['part'] }, ruby
    end
  end

  def test_the_parts_of_the_command_line_suite_add_up
    parts = legs('command-line').filter_map { |leg| leg['part'] }

    assert_equal whole(parts), parts
  end

  private

  def legs(job) = YAML.load_file(WORKFLOW).dig('jobs', job, 'strategy', 'matrix', 'include')

  def whole(parts) = (1..parts.size).map { |number| "#{number}/#{parts.size}" }
end
