# frozen_string_literal: true

require 'rake'
require 'rake/tasklib'
require 'fast_rspec/rspec/support'
require 'fast_rspec/rspec/support/ruby_features'
require_relative 'shell_escape'
require_relative 'stdlib'

module RSpec
  module Core
    # Defines a rake task that runs the specs in a process of their own.
    class RakeTask < ::Rake::TaskLib
      include ::Rake::DSL if defined?(::Rake::DSL)
      include ShellEscape

      DEFAULT_RSPEC_PATH = File.expand_path('../../../../exe/rspec', __dir__)
      DEFAULT_PATTERN = 'spec/**{,/*/**}/*_spec.rb'

      # `pattern` selects the files, unless the SPEC environment variable does.
      attr_accessor :name, :pattern, :exclude_pattern
      # Whether a failing run fails the task, and what to print then.
      attr_accessor :fail_on_error, :failure_message
      attr_accessor :verbose, :ruby_opts, :rspec_path, :rspec_opts

      if Support::Ruby.jruby?
        def with_clean_environment=(_value)
          raise ArgumentError, 'Running in a clean environment is not supported on JRuby'
        end

        def with_clean_environment = false
      else
        # Runs the specs without any environment variables.
        attr_accessor :with_clean_environment
      end

      def initialize(*args, &)
        super()
        @name = args.shift || :spec
        @ruby_opts = @rspec_opts = nil
        @verbose = true
        @fail_on_error = true
        @rspec_path = DEFAULT_RSPEC_PATH
        @pattern = DEFAULT_PATTERN
        define(args, &)
      end

      # @private
      def run_task(verbose)
        command = spec_command
        puts command if verbose
        return if with_clean_environment ? system({}, command, unsetenv_others: true) : system(command)

        puts failure_message if failure_message
        return unless fail_on_error

        warn "#{command} failed" if verbose
        exit $?.exitstatus || 1 # rubocop:disable Style/SpecialGlobalVars -- English is not worth loading for this
      end

      private

      def define(args, &block)
        desc 'Run RSpec code examples' unless ::Rake.application.last_description
        task name, *args do |_, task_args|
          RakeFileUtils.__send__(:verbose, verbose) do
            block&.call(*[self, task_args].slice(0, block.arity))
            run_task(verbose)
          end
        end
      end

      def spec_command
        [RUBY, ruby_opts, load_path_option, escape(rspec_path), files_to_run, files_to_exclude, rspec_opts]
          .flatten.reject { |part| part.nil? || part == '' }.join(' ')
      end

      def files_to_run
        return FileList[ENV.fetch('SPEC')].sort if ENV['SPEC']
        return FileList[pattern].sort.map { |file| escape(file) } unless glob?(pattern)
        return if [*rspec_opts].any?(/--pattern/)

        "--pattern #{escape(pattern)}"
      end

      # Left to rspec to expand, as the list of files may exceed what a command line can hold.
      def glob?(pattern)
        pattern.is_a?(String) && !File.exist?(pattern)
      end

      def files_to_exclude
        "--exclude-pattern #{escape(exclude_pattern)}" if exclude_pattern
      end

      # The new process must find the same RSpec as this one.
      def load_path_option
        @load_path_option ||= begin
          upstream_layout = $LOAD_PATH.grep(%r{/rspec-(core|support)[^/]*/lib})
          paths = (upstream_layout + own_load_paths).uniq
          "-I#{paths.map { |path| escape(path) }.join(File::PATH_SEPARATOR)}"
        end
      end

      def own_load_paths
        lib = File.expand_path('../../..', __dir__)
        $LOAD_PATH & [lib, File.join(lib, 'compat')]
      end
    end
  end
end
