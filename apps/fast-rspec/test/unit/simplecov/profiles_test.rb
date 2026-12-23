# frozen_string_literal: true

require 'test_helper'
require_relative 'support/project'

# Each upstream path must stand on its own, before `simplecov` itself has been required.
class SimpleCovProfilesTest < Minitest::Test
  include CoverageProject

  PROFILES = %w[bundler_filter hidden_filter rails root_filter strict test_frameworks].freeze

  def test_every_profile_path_loads_on_its_own
    in_project do |run|
      PROFILES.each do |name|
        result = run.call("require 'simplecov/profiles/#{name}'; p SimpleCov.profiles.include?(:#{name})")

        assert_equal "true\n", result.out, "#{name}: #{result.err}"
        assert_empty result.err, name
      end
    end
  end
end
