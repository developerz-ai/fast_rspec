# frozen_string_literal: true

module WebMock
  # Warns when an adapter's client is a version it was not written for.
  class VersionChecker
    def initialize(library_name, library_version, min_patch_level, max_minor_version = nil, unsupported_versions = [])
      @library_name = library_name
      @library_version = library_version
      @min_patch_level = min_patch_level
      @max_minor_version = max_minor_version
      @unsupported_versions = unsupported_versions || []
    end

    def check_version!
      if (parse(@library_version) <=> parse(@min_patch_level)).negative?
        warn_in_red("WebMock supports version #{requirement}.")
      elsif too_high?
        warn_in_red("WebMock is known to work with #{@library_name} #{requirement}. It may not work with this version.")
      end
      return unless @unsupported_versions.include?(@library_version)

      warn_in_red("WebMock does not support this version. WebMock supports versions #{requirement}.")
    end

    private

    def parse(version) = version.split('.').first(3).map(&:to_i)

    def too_high?
      return false unless @max_minor_version

      (parse(@library_version).first(2) <=> parse(@max_minor_version).first(2)).positive?
    end

    def requirement
      text = ">= #{@min_patch_level}"
      if @max_minor_version
        major, minor = parse(@max_minor_version)
        text += ", < #{major}.#{minor + 1}"
      end
      text += ", except versions #{@unsupported_versions.join(',')}" unless @unsupported_versions.empty?
      text
    end

    def warn_in_red(text)
      Kernel.warn("\e[31mYou are using #{@library_name} #{@library_version}. #{text}\e[0m")
    end
  end
end
