# frozen_string_literal: true

require 'optparse' unless defined?(OptionParser) # specs may have replaced $LOAD_PATH
require 'rbconfig'
require 'shellwords'
require_relative '../shell_escape'

module RSpec
  module Core
    module Bisect
      # Builds the commands a bisect runs and the one it finally suggests.
      class ShellCommand
        include ShellEscape

        # Quoted if the path contains spaces.
        RUBY = File.join(
          RbConfig::CONFIG['bindir'], RbConfig::CONFIG['ruby_install_name'] + RbConfig::CONFIG['EXEEXT']
        ).sub(/.*\s.*/m, '"\&"')

        attr_reader :original_cli_args

        def initialize(original_cli_args)
          @original_cli_args = original_cli_args.reject { |arg| arg.start_with?('--bisect') }
        end

        def command_for(locations, server)
          [RUBY, load_path, shell_argument(Core.path_to_executable), '--format', 'bisect-drb',
           '--drb-port', server.drb_port, *reusable_cli_options,
           *locations.map { |location| shell_argument(location) }].join(' ')
        end

        def repro_command_from(locations)
          environment = bisect_environment_hash.map { |name, value| %(#{name}="#{value}") }
          [*environment, 'rspec', *Formatters::Helpers.organize_ids(locations),
           *original_cli_args_without_locations].join(' ')
        end

        def original_locations
          parsed_cli_options.fetch(:files_or_directories_to_run)
        end

        def bisect_environment_hash
          ENV.key?('SPEC_OPTS') ? { 'SPEC_OPTS' => spec_opts_without_bisect } : {}
        end

        def spec_opts_without_bisect
          options = Shellwords.split(ENV.fetch('SPEC_OPTS', ''))
          Shellwords.join(options.reject { |option| option.start_with?('--bisect') })
        end

        private

        # JRuby's Open3 does not go through a shell that understands backslashes.
        def shell_argument(argument)
          RSpec::Support::Ruby.jruby? ? quote(argument) : escape(argument)
        end

        def load_path
          @load_path ||= "-I#{$LOAD_PATH.map { |path| shell_argument(path) }.join(':')}"
        end

        # Without those that would replace our own formatter or port.
        def reusable_cli_options
          @reusable_cli_options ||= begin
            unwanted = (port = parsed_cli_options[:drb_port]) ? ['--drb-port', port.to_s] : []
            parsed_cli_options.fetch(:formatters, []).each do |name, out|
              unwanted.push('--format', name, '-f', "-f#{name}")
              unwanted.push('--out', out, '-o', "-o#{out}") if out
            end
            original_cli_args_without_locations - unwanted
          end
        end

        def original_cli_args_without_locations
          original_cli_args - original_locations
        end

        def parsed_cli_options
          @parsed_cli_options ||= Parser.parse(@original_cli_args)
        end
      end
    end
  end
end
