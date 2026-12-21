# frozen_string_literal: true

module VCR
  class VersionChecker
    def initialize(library_name, library_version, min_version)
      @library_name = library_name
      @library_version = library_version
      @min_version = min_version
    end

    def check_version!
      return unless (numbers(@library_version) <=> numbers(@min_version)).negative?

      raise Errors::LibraryVersionTooLowError, "You are using #{@library_name} #{@library_version}. " \
                                               "VCR requires version >= #{@min_version}."
    end

    private

    def numbers(version) = version.split('.').first(3).map(&:to_i)
  end
end
