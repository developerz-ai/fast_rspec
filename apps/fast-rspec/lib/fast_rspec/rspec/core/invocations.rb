# frozen_string_literal: true

module RSpec
  module Core
    # What `rspec` does when an option asks for something other than running the suite.
    module Invocations
      # --init
      class InitializeProject
        def call(*_args)
          require 'fast_rspec/rspec/core/project_initializer'
          ProjectInitializer.new.run
          0
        end
      end

      # --drb
      class DRbWithFallback
        def call(options, err, out)
          require 'fast_rspec/rspec/core/drb'
          begin
            return DRbRunner.new(options).run(err, out)
          rescue DRb::DRbConnError
            err.puts 'No DRb server is running. Running in local process instead ...'
          end
          Runner.new(options).run(err, out)
        end
      end

      # --bisect
      class Bisect
        def call(options, err, out)
          require 'fast_rspec/rspec/core/bisect/coordinator'
          runner = Runner.new(options)
          runner.configure(err, out)
          formatter = formatter_class(options.options[:bisect]).new(out, runner.configuration.bisect_runner)
          runner.exit_code(Core::Bisect::Coordinator.bisect_with(runner, options.args, formatter))
        end

        private

        def formatter_class(argument)
          argument == 'verbose' ? Formatters::BisectDebugFormatter : Formatters::BisectProgressFormatter
        end
      end

      # --version
      class PrintVersion
        LIBRARIES = %i[Core Expectations Mocks Rails Support].freeze

        def call(_options, _err, out)
          version = Version::STRING
          version = version.split('.').first(2).join('.') unless version.match?(/[a-zA-Z]/)
          out.puts "RSpec #{version}"
          LIBRARIES.each { |name| print_library_version(name, out) }
          0
        end

        private

        def print_library_version(name, out)
          library = name.to_s.downcase
          require "rspec/#{library}/version"
          out.puts "  - rspec-#{library} #{RSpec.const_get(name)::Version::STRING}"
        rescue LoadError
          nil # not every project uses every library
        end
      end

      # --help
      PrintHelp = Struct.new(:parser, :hidden_options) do
        def call(_options, _err, out)
          out.puts parser.to_s.gsub(/^\s+(#{hidden_options.join('|')})\b.*$\n/, '')
          0
        end
      end
    end
  end
end
