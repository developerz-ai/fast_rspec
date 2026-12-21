# frozen_string_literal: true

module FastRspec
  module Batteries
    module SimpleCov
      # Finds and loads ~/.simplecov and the project's own .simplecov.
      module ConfigFiles
        NAME = '.simplecov'

        module_function

        def load_global
          path = File.join(Dir.home, NAME)
          load path if File.exist?(path)
        rescue ArgumentError
          nil # this user has no home directory, hence no global configuration
        end

        # The nearest file at or above `root`; the filesystem's root is not searched.
        def load_project(root)
          path = project_file(root)
          load path if path
        rescue LoadError, StandardError => e
          warn "Warning: Error occurred while trying to load #{path}. Error message: #{e.message}"
        end

        def project_file(dir)
          until dir == File.dirname(dir)
            path = File.join(dir, NAME)
            return path if File.exist?(path)

            dir = File.dirname(dir)
          end
        end
      end
    end
  end
end
