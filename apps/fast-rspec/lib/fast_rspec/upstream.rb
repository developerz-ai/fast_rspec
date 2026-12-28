# frozen_string_literal: true

require_relative 'upstream_minitest'

module FastRspec
  class Error < StandardError; end

  # The gems rebuilt here, where another gem still brings them into the bundle: minitest-reporters
  # needs minitest, rspec-its needs rspec-core. Bundler puts a gem's files ahead of those of the
  # gems before it, by name and dependencies first, so there a plain `require 'minitest'` finds
  # upstream's until something loads fast_rspec. Whoever ends up in such a run has to hear of it.
  #
  # Upstream's Minitest 5 loads this file through our plugin, any suite through a battery of ours.
  # So all it may do is to start over where that is still possible, and else to say something when
  # the process ends.
  module Upstream
    autoload :CommandLine, File.expand_path('upstream/command_line.rb', __dir__)

    # The gem behind each of our batteries.
    BATTERIES = { simplecov: 'simplecov', webmock: 'webmock', vcr: 'vcr', faker: 'faker',
                  factory_bot: 'factory_bot', database_cleaner: 'database_cleaner-core' }.freeze
    # The gems rebuilt here, those of one library together: if one of them is upstream's, all have to be.
    REBUILT = [
      %w[rspec rspec-core rspec-expectations rspec-mocks rspec-support rspec-rails], %w[minitest minitest-mock],
      %w[webmock], %w[vcr], %w[faker], %w[factory_bot factory_bot_rails],
      %w[simplecov simplecov-html simplecov_json_formatter],
      %w[database_cleaner database_cleaner-core database_cleaner-active_record database_cleaner-mongo
         database_cleaner-mongoid database_cleaner-redis database_cleaner-sequel]
    ].freeze

    FIRST_LINE = "`require 'fast_rspec'` the first line of"
    REMEDIES = {
      'rspec-core' => "Take `gem 'rspec-core'` out of the Gemfile if it is there, and make #{FIRST_LINE} " \
                      'spec/spec_helper.rb. Or start the suite with `bundle exec fast_rspec`.',
      'minitest' => "Make #{FIRST_LINE} test/test_helper.rb."
    }.freeze
    # Rake's Minitest::TestTask loads Minitest ahead of every file.
    PRELUDE = %(`t.test_prelude = 'require "fast_rspec"'` to the Minitest::TestTask)

    # The process that started over, which keeps its number.
    STARTED_OVER = 'FAST_RSPEC_STARTED_OVER'
    private_constant :STARTED_OVER

    class << self
      # What to require for a gem's code.
      def feature(gem) = gem == 'simplecov-html' ? gem : gem.tr('-', '/')

      # For `require 'fast_rspec'`. Half of upstream's framework and half of ours would fail in ways nobody can
      # make sense of, so a suite that is about to run on upstream's does not get past this.
      def replace_runner!
        asked! if respond_to?(:asked!) # what the files in lib/compat bring along
        gem = runner
        replace!(gem) if gem
      end

      def replace!(gem)
        start_over(gem)
        @refused = true
        raise Error, runner_message(gem, gem == 'minitest' ? way_ahead : REMEDIES.fetch(gem))
      end

      # Bundler.require goes by the order of the Gemfile. So a gem above ours, rspec-sidekiq say, may have loaded
      # upstream's library, in a server, a console or a rake task as well, where there is no suite that has to run on
      # ours. That library stays, and what else belongs to it is found ahead of ours.
      def leave_what_is_loaded
        return unless Gem.loaded_specs.key?('fast_rspec')

        gems = REBUILT.select { |library| library.any? { |gem| loaded?(gem) } }.flatten
        $LOAD_PATH.unshift(*Gem.loaded_specs.values_at(*gems).compact.flat_map(&:full_require_paths))
        replace_late(::RSpec::Core::Runner, 'rspec-core') if upstream_rspec?
        replace_late(::Minitest, 'minitest') if FastRspec.upstream_minitest?
      end

      # Upstream's framework comes first where a Rakefile, a test file or `bundle exec`, which picks
      # the `rspec` command that was installed last, loads it before the project's helper. Until the
      # first test, the same command can start over with ours. Not where only the files are used,
      # without the gem: upstream's RSpec runs the suites of other gems against our batteries that
      # way.
      def start_over(gem = runner)
        return unless gem && Gem.loaded_specs.key?('fast_rspec') && still_loading?(gem)
        return if ENV[STARTED_OVER] == Process.pid.to_s

        command = own_command
        return unless command

        warn "fast_rspec: starting over, because upstream #{gem} was loaded first" if ENV['FAST_RSPEC_DEBUG'] == '1'
        lib = File.expand_path('..', __dir__)
        exec({ STARTED_OVER => Process.pid.to_s }, RbConfig.ruby, "-I#{lib}/compat", "-I#{lib}", *command)
      end

      # Without fast_rspec in the bundle it is none of our business.
      def warn_about_runner
        gem = runner if Gem.loaded_specs.key?('fast_rspec') && !@refused
        say(runner_message(gem, REMEDIES.fetch(gem))) if gem
      end

      # Batteries that were loaded from upstream's gem before ours could be.
      def loaded_batteries = BATTERIES.select { |_, gem| loaded?(gem) }.keys

      def warn_about_batteries(names)
        gems = BATTERIES.values_at(*names)
        lost = ' What workers cover is missing from its report.' if gems.include?('simplecov')
        say("#{gems.join(', ')} came from upstream's gem, which was loaded before fast_rspec.#{lost} " \
            "Make #{FIRST_LINE} test_helper.rb or spec_helper.rb.")
      end

      private

      # For a file that is a suite after all: `autorun` is what it begins with. A script may call RSpec's runner itself.
      def replace_late(framework, gem)
        late = Module.new { define_method(:autorun) { super().tap { Upstream.replace!(gem) } } }
        late.define_method(:run) { |*| Upstream.replace!(gem) } if gem == 'rspec-core'
        framework.singleton_class.prepend(late)
      end

      # The upstream framework that is running this suite.
      def runner
        if upstream_rspec? && (rspec_command? || ::RSpec.world.example_groups.any?) then 'rspec-core'
        elsif FastRspec.upstream_minitest? && ::Minitest.class_variable_defined?(:@@installed_at_exit) &&
              ::Minitest.class_variable_get(:@@installed_at_exit)
          'minitest'
        end
      end

      def upstream_rspec? = defined?(::RSpec::Core::Runner) && !ours?(::RSpec::Core::Runner.instance_method(:run))

      # Upstream's, or a file that `rspec/autorun` runs.
      def rspec_command? = File.basename($PROGRAM_NAME) == 'rspec' || ::RSpec::Core::Runner.installed_at_exit?

      # Whether this process is there to run tests, and has not begun to.
      def still_loading?(gem)
        if gem == 'minitest'
          return !const_defined?(:TESTS_LOADED) && ::Minitest.respond_to?(:seed) && ::Minitest.seed.nil?
        end

        rspec_command? && ::RSpec.world.example_groups.empty?
      end

      # The command that started this process, with our program in place of upstream's.
      def own_command
        name = File.basename($PROGRAM_NAME)
        command = CommandLine.current || ([*load_path_options, $PROGRAM_NAME, *ARGV] if name == 'rspec')
        place = CommandLine.place_of(name, command) if command && %w[minitest rspec].include?(name)
        program = File.expand_path($PROGRAM_NAME)
        command[place] = hands_over?(program) ? program : File.expand_path("../../exe/#{name}", __dir__) if place
        command
      end

      # What `ruby -I` has put ahead, where the system does not tell: all but Ruby's own directories and those that
      # the gems and RUBYLIB bring along again.
      def load_path_options
        again = Gem.loaded_specs.each_value.flat_map(&:full_require_paths) +
                ENV['RUBYLIB'].to_s.split(File::PATH_SEPARATOR)
        ahead = $LOAD_PATH.take_while { |directory| directory != RbConfig::CONFIG['sitelibdir'] }
        (ahead - again).map { |directory| "-I#{directory}" }
      end

      # As a `bin/rspec` of the project's does with `load Gem.bin_path('rspec-core', 'rspec')`. It may set up something
      # first, and what upstream's program loads the next time is ours. Those that RubyGems has made do no more.
      # With `ruby -S` the command line has the bare name, and by now another program may be found under it.
      def hands_over?(path)
        [*Gem.path, Gem.bindir].none? { |gems| path.start_with?("#{gems}/") } && File.file?(path) &&
          File.binread(path).include?('bin_path')
      end

      # The helper's first line came too late, and this process could not start over.
      def way_ahead
        other = "make #{FIRST_LINE} the file that loads Minitest"
        other = "add #{PRELUDE} in the Rakefile" if $PROGRAM_NAME == '-e'
        "It was loaded before test/test_helper.rb: start the suite with `bundle exec fast_rspec`, or #{other}."
      end

      def ours?(method) = method.source_location.first.start_with?(File.expand_path('..', __dir__))

      def runner_message(gem, remedy)
        "upstream #{gem} is running this suite, not fast_rspec: another gem needs it, or the Gemfile names it. " \
          "#{remedy} `bundle exec fast_rspec doctor` checks the rest."
      end

      def loaded?(gem)
        spec = Gem.loaded_specs[gem]
        !spec.nil? && spec.full_require_paths.any? { |path| $LOADED_FEATURES.include?("#{path}/#{feature(gem)}.rb") }
      end

      def say(text)
        $stdout.flush # or in a log this ends up above the summary
        $stderr.puts("fast_rspec: #{text}") # rubocop:disable Style/StderrPuts -- `warn` is silent under -W0
      end
    end
  end

  Upstream.start_over
  # Not before: what starts the suite may be loaded after us, and at the end it cannot be missed.
  loaded_by = Process.pid
  at_exit { Upstream.warn_about_runner if Process.pid == loaded_by }
end
