# frozen_string_literal: true

module RSpec
  module Core
    class Parser
      # The options, grouped as in the output of --help.
      module Sections
        FILTERING_HELP = <<~HELP.gsub(/^(?=.)/, '  ')

          **** Filtering/tags ****

            In addition to the following options for selecting specific files, groups, or
            examples, you can select individual examples by appending the line number(s) to
            the filename:

              rspec path/to/a_spec.rb:37:87

            You can also pass example ids enclosed in square brackets:

              rspec path/to/a_spec.rb[1:5,1:6] # run the 5th and 6th examples/groups defined in the 1st group

        HELP

        TAG_VALUES = { nil => true, 'true' => true, 'false' => false, 'nil' => nil }.freeze

        private

        def define_run_options(parser, options)
          define_loading_options(parser, options)
          define_order_options(parser, options)
          define_exit_options(parser, options)
          define_drb_options(parser, options)
        end

        def define_loading_options(parser, options)
          parser.on('-I PATH', 'Specify PATH to add to $LOAD_PATH (may be used more than once).') do |dirs|
            (options[:libs] ||= []).concat(dirs.split(File::PATH_SEPARATOR))
          end

          parser.on('-r', '--require PATH', 'Require a file.') do |path|
            (options[:requires] ||= []) << path
          end

          parser.on('-O', '--options PATH', 'Specify the path to a custom options file.') do |path|
            options[:custom_options_file] = path
          end
        end

        def define_order_options(parser, options)
          parser.on('--order TYPE[:SEED]', 'Run examples by the specified order type.',
                    '  [defined]           examples and groups are run in the order they are defined',
                    '  [rand]              randomize the order of groups and examples',
                    '  [random]            alias for rand',
                    '  [random:SEED]       e.g. --order random:123',
                    '  [recently-modified] run the most recently modified files first') do |order|
            options[:order] = order
          end

          parser.on('--seed SEED', Integer, 'Equivalent of --order rand:SEED.') do |seed|
            options[:order] = "rand:#{seed}"
          end

          parser.on('--bisect[=verbose]', 'Repeatedly runs the suite in order to isolate the failures to the ',
                    '  smallest reproducible case.') do |argument|
            options[:bisect] = argument || true
            options[:runner] = Invocations::Bisect.new
          end
        end

        def define_exit_options(parser, options)
          parser.on('--[no-]fail-fast[=COUNT]',
                    'Abort the run after a certain number of failures (1 by default).') do |argument|
            options[:fail_fast] = failure_limit_from(argument)
          end

          parser.on('--failure-exit-code CODE', Integer,
                    'Override the exit code used when there are failing specs.') do |code|
            options[:failure_exit_code] = code
          end

          parser.on('--error-exit-code CODE', Integer,
                    'Override the exit code used when there are errors loading or running specs outside of ' \
                    'examples.') do |code|
            options[:error_exit_code] = code
          end
        end

        def failure_limit_from(argument)
          return 1 if argument.nil? || argument == true
          return false if [false, 0, '0'].include?(argument)

          Integer(argument)
        rescue ArgumentError
          RSpec.warning "Expected an integer value for `--fail-fast`, got: #{argument.inspect}", call_site: nil
          nil
        end

        def define_drb_options(parser, options)
          parser.on('-X', '--[no-]drb', 'Run examples via DRb.') do |use_drb|
            options[:drb] = use_drb
            options[:runner] = Invocations::DRbWithFallback.new if use_drb
          end

          parser.on('--drb-port PORT', 'Port to connect to the DRb server.') do |port|
            options[:drb_port] = port.to_i
          end
        end

        def define_output_options(parser, options)
          parser.separator("\n  **** Output ****\n\n")
          define_formatter_options(parser, options)
          define_color_options(parser, options)
          define_detail_options(parser, options)
        end

        def define_formatter_options(parser, options)
          parser.on('-f', '--format FORMATTER', 'Choose a formatter.',
                    '  [p]rogress (default - dots)',
                    '  [d]ocumentation (group and example names)',
                    '  [h]tml',
                    '  [j]son',
                    '  [f]ailures ("file:line:reason", suitable for editors integration)',
                    '  custom formatter class name') do |formatter|
            (options[:formatters] ||= []) << [formatter]
          end

          parser.on('-o', '--out FILE',
                    'Write output to a file instead of $stdout. This option applies',
                    '  to the previously specified --format, or the default format',
                    '  if no format is specified.') do |file|
            (options[:formatters] ||= [['progress']]).last << file
          end

          parser.on('--deprecation-out FILE', 'Write deprecation warnings to a file instead of $stderr.') do |file|
            options[:deprecation_stream] = file
          end

          parser.on('-b', '--backtrace', 'Enable full backtrace.') { options[:full_backtrace] = true }
        end

        def define_color_options(parser, options)
          parser.on('-c', '--color', '--colour', '') do
            options[:color] = true
            options[:color_mode] = :automatic
          end

          parser.on('--force-color', '--force-colour',
                    'Force the output to be in color, even if the output is not a TTY') do
            abort 'Please only use one of `--force-color` and `--no-color`' if options[:color_mode] == :off
            options[:color_mode] = :on
          end

          parser.on('--no-color', '--no-colour',
                    'Force the output to not be in color, even if the output is a TTY') do
            abort 'Please only use one of --force-color and --no-color' if options[:color_mode] == :on
            options[:color_mode] = :off
          end
        end

        def define_detail_options(parser, options)
          parser.on('-p', '--[no-]profile [COUNT]',
                    'Enable profiling of examples and list the slowest examples (default: 10).') do |argument|
            options[:profile_examples] = profile_count_from(argument)
          end

          parser.on('--dry-run', 'Print the formatter output of your suite without',
                    '  running any examples or hooks') { options[:dry_run] = true }

          parser.on('-w', '--warnings', 'Enable ruby warnings') do
            Warning[:deprecated] = true
            $VERBOSE = true
          end
        end

        def profile_count_from(argument)
          return true if argument.nil?
          return false if argument == false

          Integer(argument)
        rescue ArgumentError
          RSpec.warning 'Non integer specified as profile count, separate your path from options with -- e.g. ' \
                        "`rspec --profile -- #{argument}`", call_site: nil
          true
        end

        def define_filter_options(parser, options)
          parser.separator FILTERING_HELP
          define_failure_filters(parser, options)
          define_file_filters(parser, options)
          define_name_filters(parser, options)
          define_tag_filter(parser, options)

          parser.on('--default-path PATH', 'Set the default path where RSpec looks for examples (can',
                    '  be a path to a file or a directory).') { |path| options[:default_path] = path }
        end

        def define_failure_filters(parser, options)
          parser.on('--only-failures', 'Filter to just the examples that failed the last time they ran.') do
            configure_only_failures(options)
          end

          parser.on('-n', '--next-failure', 'Apply `--only-failures` and abort after one failure.',
                    '  (Equivalent to `--only-failures --fail-fast --order defined`)') do
            configure_only_failures(options)
            options[:fail_fast] = 1
            options[:order] ||= 'defined'
          end
        end

        def configure_only_failures(options)
          options[:only_failures] = true
          add_tag_filter(options, :inclusion_filter, :last_run_status, 'failed')
        end

        def define_file_filters(parser, options)
          parser.on('-P', '--pattern PATTERN',
                    'Load files matching pattern (default: "spec/**/*_spec.rb").') do |pattern|
            options[:pattern] = [options[:pattern], pattern].compact.join(',')
          end

          parser.on('--exclude-pattern PATTERN',
                    'Load files except those matching pattern. Opposite effect of --pattern.') do |pattern|
            options[:exclude_pattern] = pattern
          end
        end

        def define_name_filters(parser, options)
          parser.on('-e', '--example STRING', 'Run examples whose full nested names include STRING (may be',
                    '  used more than once)') do |string|
            (options[:full_description] ||= []) << Regexp.new(Regexp.escape(string))
          end

          parser.on('-E', '--example-matches REGEX', 'Run examples whose full nested names match REGEX (may be',
                    '  used more than once)') do |source|
            (options[:full_description] ||= []) << Regexp.new(source)
          end
        end

        def define_tag_filter(parser, options)
          parser.on('-t', '--tag TAG[:VALUE]',
                    'Run examples with the specified tag, or exclude examples',
                    'by adding ~ before the tag.',
                    '  - e.g. ~slow',
                    '  - TAG is always converted to a symbol') do |tag|
            filter_type = tag.start_with?('~') ? :exclusion_filter : :inclusion_filter
            name, value = tag.sub(/^(~@|~|@)/, '').split(':', 2)
            add_tag_filter(options, filter_type, name.to_sym, tag_value_from(value))
          end
        end

        def tag_value_from(value)
          return TAG_VALUES[value] if TAG_VALUES.key?(value)

          case value
          when /^:/ then value[1..].to_sym
          when /^\d+$/ then Integer(value, 10)
          when /^\d+\.\d+$/ then Float(value)
          else value
          end
        end

        def add_tag_filter(options, filter_type, tag_name, value)
          (options[filter_type] ||= {})[tag_name] = value
        end

        def define_utility_options(parser, options)
          parser.separator("\n  **** Utility ****\n\n")

          parser.on('--init', 'Initialize your project with RSpec.') do
            options[:runner] = Invocations::InitializeProject.new
          end

          parser.on('-v', '--version', 'Display the version.') do
            options[:runner] = Invocations::PrintVersion.new
          end
        end
      end
    end
  end
end
