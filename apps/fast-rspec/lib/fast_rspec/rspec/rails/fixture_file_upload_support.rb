# frozen_string_literal: true

module RSpec
  module Rails
    # `fixture_file_upload` for spec types that do not get it from Rails.
    module FixtureFileUploadSupport
      # Holds Rails' implementation, which brings request helpers no example asked for.
      class RailsFixtureFileWrapper
        include ::ActionDispatch::TestProcess if defined?(::ActionDispatch::TestProcess)
        include ActiveSupport::Testing::FileFixtures

        # Rails reads the directory from the class, so each gets its own.
        def self.for(directory)
          directory = directory.to_s
          Class.new(self) { self.file_fixture_path = directory unless directory.strip.empty? }.new
        end
      end

      def fixture_file_upload(...)
        directory = file_fixture_path if respond_to?(:file_fixture_path)
        directory ||= RSpec.configuration.fixture_paths&.first
        RailsFixtureFileWrapper.for(directory).fixture_file_upload(...)
      end
    end
  end
end
