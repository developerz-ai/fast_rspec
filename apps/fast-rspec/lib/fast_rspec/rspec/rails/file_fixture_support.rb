# frozen_string_literal: true

require 'active_support/testing/file_fixtures'

module RSpec
  module Rails
    # `file_fixture('a.txt')`, rooted at `config.file_fixture_path`.
    module FileFixtureSupport
      extend ActiveSupport::Concern
      include ActiveSupport::Testing::FileFixtures

      # For other classes that include this, such as `FactoryBot::SyntaxRunner`. `GroupDefaults` sees to groups, whose
      # base class has this module before there are settings.
      included do
        self.file_fixture_path = FileFixtureSupport.root unless self == RSpec::Core::ExampleGroup
      end

      @roots = {}

      # The setting as an absolute path, as in a Rails test: a spec may change the directory. One object for each
      # setting, by which groups see that nothing has changed.
      def self.root
        path = RSpec.configuration.file_fixture_path
        @roots[path] ||= path.is_a?(Pathname) ? path.expand_path : File.expand_path(path) if path
      end
    end
  end
end
