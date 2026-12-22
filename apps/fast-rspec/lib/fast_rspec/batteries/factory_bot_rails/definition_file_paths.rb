# frozen_string_literal: true

module FactoryBotRails
  # The definition paths in the shape Rails' file watchers take.
  class DefinitionFilePaths
    def initialize(definition_file_paths)
      @paths = definition_file_paths.map(&:to_s)
    end

    def files = @paths.map { |path| "#{path}.rb" }.select { |file| File.exist?(file) }
    def directories = @paths.select { |path| Dir.exist?(path) }.to_h { |path| [path, [:rb]] }
    def any? = files.any? || directories.any?
  end
end
