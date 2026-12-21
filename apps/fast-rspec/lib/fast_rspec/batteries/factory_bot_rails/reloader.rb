# frozen_string_literal: true

require_relative 'definition_file_paths'

module FactoryBotRails
  # Reloads definitions when a factory file changes, and with the app's classes.
  class Reloader
    def initialize(app)
      @app = app
      @paths = DefinitionFilePaths.new(::FactoryBot.definition_file_paths)
    end

    def run
      return unless @paths.any?

      watcher = @app.config.file_watcher.new(@paths.files, @paths.directories) { ::FactoryBot.reload }
      @app.reloader.to_prepare { watcher.execute }
      @app.reloaders << watcher
    end
  end
end
