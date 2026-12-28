# frozen_string_literal: true

module FastRspec
  module Batteries
    module SimpleCov
      # Finds and loads ~/.simplecov and the project's own .simplecov.
      module ConfigFiles
        NAME = '.simplecov'

        module_function

        # Errors in the file are the user's to see, as upstream's are.
        def load_global
          home = self.home or return
          path = File.join(home, NAME)
          load path if File.exist?(path)
        end

        def home
          Dir.home
        rescue ArgumentError
          nil # this user has no home directory, hence no global configuration
        end

        # The nearest file at or above `root`; the filesystem's root is not searched.
        def load_project(root)
          path = project_file(root) or return
          @loading = true
          load path
        rescue LoadError, StandardError => e
          warn "Warning: Error occurred while trying to load #{path}. Error message: #{e.message}"
        ensure
          @loading = false
        end

        # While the project's file runs.
        def loading? = @loading ? true : false

        # Runs a file for what it sets: a `SimpleCov.start` in it measures nothing.
        def read(path)
          @only_reading = true
          load path
        ensure
          @only_reading = false
        end

        def only_reading? = @only_reading ? true : false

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
