# frozen_string_literal: true

module Minitest
  # Turns ARGV into the options hash that reporters and plugins read.
  class CommandLine
    USAGE = if Minitest.legacy_api?
              ['Usage: rake test [A=options]        (see Minitest::TestTask for more options)',
               'minitest [paths] [options]   (with minitest-sprint gem)',
               'ruby path/to/test.rb [options]']
            else
              ['Usage: minitest [paths]     [options]',
               'ruby path/to/test.rb [options]',
               'rake test          [A=options] (see Minitest::TestTask for more options)']
            end.freeze

    MAX_SEED = 0xFFFF
    NEEDS_QUOTES = /[\s|&<>$()]/

    # `plugins` is called with the parser and the options, to let plugins add their own.
    def initialize(args, &plugins)
      @args = args
      @plugins = plugins
      @options = { io: $stdout }
    end

    def options
      given = @args.dup
      warn '--no-plugins is a no-op' if !Minitest.legacy_api? && @args.delete('--no-plugins')
      parse
      given -= @args
      @options[:seed] ||= default_seed.tap { |seed| given << '--seed' << seed.to_s }
      @options[:args] = given.map { |arg| arg.match?(NEEDS_QUOTES) ? arg.inspect : arg }.join(' ')
      @options
    end

    private

    # srand returns the seed it replaces, so the second call reads the one the first call drew.
    def default_seed
      srand
      (ENV['SEED'] || srand).to_i % MAX_SEED
    end

    # Plugins may do with the parser whatever OptionParser can.
    def parse
      return if @plugins.nil? && (rest = FastRspec::Switches.new { |opts| define(opts) }.read(@args)) &&
                @args.replace(rest)

      parser = OptionParser.new { |opts| define(opts) }
      parser.parse!(@args)
    rescue OptionParser::InvalidOption => e
      puts '', e, '', parser
      exit 1
    end

    def define(opts)
      opts.program_name = 'minitest'
      opts.version = VERSION
      opts.banner = "#{USAGE.join("\n   or: ")}\n\n"
      define_help(opts)
      define_output(opts)
      define_filters(opts)
      define_warnings(opts)
      @plugins&.call(opts, @options)
    end

    def define_help(opts)
      opts.on('-h', '--help', 'Display this help.') { print_and_exit(opts) }
      if Minitest.legacy_api?
        opts.on('--no-plugins', 'Bypass minitest plugin auto-loading (or env: MT_NO_PLUGINS=1).')
      else
        opts.on('-V', '--version', 'Display the version.') { print_and_exit("#{opts.program_name} #{VERSION}") }
      end
    end

    # minitest 6 leaves without running at_exit, where a test run may be waiting.
    def print_and_exit(text)
      puts text
      exit if Minitest.legacy_api?

      $stdout.flush
      exit!(true)
    end

    def define_output(opts)
      opts.on('-s', '--seed SEED', Integer, 'Sets random seed. Also via env, eg: SEED=42') do |seed|
        @options[:seed] = seed
      end
      opts.on('-v', '--verbose', 'Verbose. Print each name as they run.') { @options[:verbose] = true }
      opts.on('-q', '--quiet', 'Quiet. Show no dots while processing files.') { @options[:quiet] = true }
      opts.on('--show-skips', 'Show skipped at the end of run.') { @options[:show_skips] = true }
    end

    def define_filters(opts)
      include_text = 'Include /regexp/ or string for run.'
      if Minitest.legacy_api?
        opts.on('-n', '--name PATTERN', include_text) { |pattern| @options[:filter] = pattern }
        define_alias(opts, 'n' => 'i', 'name' => 'include')
      else
        define_bisect(opts)
        opts.on('-i', '--include PATTERN', include_text) { |pattern| @options[:include] = pattern }
        define_alias(opts, 'i' => 'n', 'include' => 'name')
      end
      opts.on('-e', '--exclude PATTERN', 'Exclude /regexp/ or string from run.') do |pattern|
        @options[:exclude] = pattern
      end
      define_alias(opts, 'e' => 'x')
      opts.on('-S', '--skip CODES', String, 'Skip reporting of certain types of results (eg E).') do |codes|
        @options[:skip] = codes.chars
      end
    end

    def define_bisect(opts)
      return unless File.basename($PROGRAM_NAME).include?('minitest')

      opts.on('-b', '--bisect', 'Run minitest in bisect-mode to isolate flaky tests.')
    end

    # Accepted, but left out of --help.
    def define_alias(opts, names)
      names.each do |from, to|
        switches = from.size == 1 ? opts.top.short : opts.top.long
        switches[to] = switches.fetch(from)
      end
    end

    def define_warnings(opts)
      flag, period = Minitest.legacy_api? ? ['-W[error]', nil] : ['-W[<error>]', '.']
      opts.on(flag, String, "Turn Ruby warnings into errors#{period}") do |category|
        @options[:Werror] = true
        [nil, 'error', 'all'].include?(category) ? raise_on_warnings : enable_warning(category.to_sym)
      end
    end

    def raise_on_warnings
      require_relative 'error_on_warning'
      $VERBOSE = true
      Warning[:deprecated] = true
    end

    def enable_warning(category)
      return Warning[category] = true if Minitest.legacy_api? || warning_categories.include?(category)

      warn "Unknown warning category: #{category.to_s.inspect}"
      warn "Known categories: #{warning_categories.join(', ')}"
      exit!
    end

    # Warning.categories arrived in Ruby 3.4.
    def warning_categories
      Warning.respond_to?(:categories) ? Warning.categories : %i[deprecated experimental performance]
    end
  end
end
