# frozen_string_literal: true

module RSpec
  module Core
    class Configuration
      # Finding and loading spec files, and the paths added to $LOAD_PATH for them.
      module SpecFiles
        DEFAULT_PATTERN = '**{,/*/**}/*_spec.rb'

        def self.included(configuration)
          configuration.class_exec do
            add_read_only_setting :default_path
            add_setting :project_source_dirs
            define_reader :requires
            define_reader :libs
            define_reader :pattern
            define_reader :exclude_pattern
            attr_writer :files_to_run
            attr_reader :loaded_spec_files
          end
        end

        def default_path=(path)
          project_source_dirs << path
          @default_path = path
        end

        def pattern=(value)
          update_pattern(:pattern, value)
        end

        def exclude_pattern=(value)
          update_pattern(:exclude_pattern, value)
        end

        def libs=(libs)
          libs.each do |lib|
            @libs.unshift(lib)
            $LOAD_PATH.unshift(lib)
          end
        end

        # @private
        def requires=(paths)
          directories = ['lib', default_path].select { |path| File.directory?(path) }
          RubyProject.add_to_load_path(*directories)
          paths.each do |path|
            load_file_handling_errors(:require, path)
            @requires << path
          end
        end

        # Bare `rspec` means `rspec spec`, but only for the command: `ruby some_spec.rb` with
        # autorun must not load the whole suite.
        def files_or_directories_to_run=(*files)
          files = files.flatten
          files << default_path if files.empty? && default_path && (command == 'rspec' || Runner.running_in_drb?)
          @files_or_directories_to_run = files
          @files_to_run = nil
        end

        def files_to_run
          @files_to_run ||= get_files_to_run(@files_or_directories_to_run)
        end

        # @private
        def load_spec_files
          # With `ruby some_spec.rb` the groups exist before we get here.
          loaded_spec_files.merge(world.registered_example_group_files)
          files_to_run.uniq.each do |path|
            file = File.expand_path(path)
            load_file_handling_errors(:load, file)
            loaded_spec_files << file
          end
          @spec_files_loaded = true
        end

        # @private
        def in_project_source_dir_regex
          Regexp.union(project_source_dirs.map { |dir| %r{\A#{Regexp.escape(File.expand_path(dir))}/} })
        end

        private

        def initialize_spec_files
          @default_path = 'spec'
          @project_source_dirs = %w[spec lib app]
          @pattern = DEFAULT_PATTERN
          @exclude_pattern = ''
          @requires = []
          @libs = []
          @files_or_directories_to_run = []
          @loaded_spec_files = Set.new
          @spec_files_loaded = false
        end

        def command = $PROGRAM_NAME.split('/').last

        def update_pattern(name, value)
          if @spec_files_loaded
            RSpec.warning "Configuring `#{name}` to #{value} has no effect since RSpec has already loaded " \
                          'the spec files.'
          end
          instance_variable_set(:"@#{name}", value)
          @files_to_run = nil
        end

        # Remaining files are still loaded after an error, to report every one of them.
        def load_file_handling_errors(method, file)
          __send__(method, file)
        rescue LoadError => e
          suggestions = DidYouMean.new(Metadata.relative_path(file)).call
          report_load_error(e, file, "An error occurred while loading %s.#{suggestions}")
        rescue SyntaxError => e
          quit_loading(e, file, 'a `raise SyntaxError`')
        rescue Support::AllExceptionsExceptOnesWeMustNotRescue => e
          report_load_error(e, file, 'An error occurred while loading %s.')
        rescue SystemExit => e
          quit_loading(e, file, 'an `exit` / `raise SystemExit`')
          raise
        end

        def report_load_error(error, file, message)
          reporter.notify_non_example_exception(error, message.sub('%s') { Metadata.relative_path(file) })
          RSpec.world.wants_to_quit = true
        end

        def quit_loading(error, file, cause)
          reporter.notify_non_example_exception(
            error, "While loading #{Metadata.relative_path(file)} #{cause} occurred, RSpec will now quit."
          )
          RSpec.world.rspec_is_quitting = true
        end

        def get_files_to_run(paths)
          # A pattern without `**` in front is relative to the project rather than to a path.
          paths += [Dir.getwd] unless pattern.split('/').first.include?('**')
          files = paths.flat_map do |path|
            path = path.tr(File::ALT_SEPARATOR, '/') if File::ALT_SEPARATOR
            File.directory?(path) ? files_in(path) : file_from_argument(path)
          end.uniq
          only_failures? ? only_files_with_failures(files) : files
        end

        def files_in(directory)
          matching_files(directory, pattern) - matching_files(directory, exclude_pattern)
        end

        def matching_files(directory, pattern)
          Dir[file_glob(directory, pattern)].map { |file| File.expand_path(file) }.sort.uniq
        end

        def file_glob(directory, pattern)
          alternatives = "{#{pattern.gsub(/\s*,\s*/, ',')}}"
          if pattern.match?(%r{^(\./)?#{Regexp.escape(directory)}}) || absolute_pattern?(pattern)
            alternatives
          else
            File.join(directory, alternatives)
          end
        end

        def absolute_pattern?(pattern)
          return pattern.start_with?('/') unless RSpec::Support::OS.windows?

          pattern.match?(/\A[A-Z]:\\/) || pattern.start_with?('\\\\')
        end

        # Turns `file.rb:12:30` and `file.rb[1:2]` into filters for that file.
        def file_from_argument(argument)
          if (match = argument.match(/^(.*?)((?::\d+)+)$/))
            path = match[1]
            filter_manager.add_location(path, match[2].split(':').drop(1).map(&:to_i))
          else
            path, scoped_ids = Example.parse_id(argument)
            filter_manager.add_ids(path, scoped_ids.split(/\s*,\s*/)) if scoped_ids
          end

          path == default_path ? [] : File.expand_path(path)
        end
      end
    end
  end
end
