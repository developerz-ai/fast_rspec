# frozen_string_literal: true

require 'active_support/testing/file_fixtures'

module RSpec
  module Rails
    # `file_fixture('a.txt')`, rooted at `config.file_fixture_path`.
    module FileFixtureSupport
      extend ActiveSupport::Concern
      include ActiveSupport::Testing::FileFixtures
    end
  end
end
