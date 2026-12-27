# frozen_string_literal: true

module RSpec
  module Core
    # Turns command line arguments into a hash of options.
    class Parser
      autoload :Sections, 'fast_rspec/rspec/core/option_parser/sections'

      BANNER = "Usage: rspec [options] [files or directories]\n\n"
      # Rejected explicitly, as OptionParser would take them for abbreviations of others.
      INVALID_OPTIONS = %w[-d --I].freeze
      HIDDEN_OPTIONS = (INVALID_OPTIONS + %w[-c]).freeze

      # `source` names where the arguments came from, for the error message.
      def self.parse(args, source = nil)
        new(args).parse(source)
      end

      attr_reader :original_args

      def initialize(original_args)
        @original_args = original_args
      end

      def parse(source = nil)
        return { files_or_directories_to_run: [] } if original_args.empty?

        args = original_args.dup
        options = args.delete('--tty') ? { tty: true } : {}
        if args.any? { |arg| arg.start_with?('-') }
          extend Sections # not loaded for a run without any options

          args = quickly(args, options) || fully(args, options, source)
        end
        options[:files_or_directories_to_run] = args
        options
      end

      private

      def quickly(args, options) = FastRspec::Switches.new { |parser| define(parser, options) }.read(args)

      def fully(args, options, source)
        require 'optparse' unless defined?(::OptionParser) # specs may have replaced $LOAD_PATH
        parser(options).parse(args)
      rescue OptionParser::InvalidOption => e
        abort "#{e.message}#{" (defined in #{source})" if source}\n\n" \
              'Please use --help for a listing of valid options'
      end

      # By upstream's name: ci-queue overrides it to add options of its own.
      def parser(options)
        OptionParser.new do |parser|
          parser.summary_width = 34
          parser.banner = BANNER
          define(parser, options)
          define_help(parser, options)
        end
      end

      def define(parser, options)
        define_run_options(parser, options)
        define_output_options(parser, options)
        define_filter_options(parser, options)
        define_utility_options(parser, options)
      end

      def define_help(parser, options)
        parser.on_tail('-h', '--help', "You're looking at it.") do
          options[:runner] = Invocations::PrintHelp.new(parser, HIDDEN_OPTIONS)
        end

        INVALID_OPTIONS.each do |option|
          parser.on(option) { raise OptionParser::InvalidOption }
        end
      end
    end
  end
end
