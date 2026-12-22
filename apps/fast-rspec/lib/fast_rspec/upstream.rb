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
    # The gem behind each of our batteries.
    BATTERIES = { simplecov: 'simplecov', webmock: 'webmock', vcr: 'vcr', faker: 'faker',
                  factory_bot: 'factory_bot', database_cleaner: 'database_cleaner-core' }.freeze

    FIRST_LINE = "`require 'fast_rspec'` the first line of"
    REMEDIES = {
      'rspec-core' => "Take `gem 'rspec-core'` out of the Gemfile if it is there, and make #{FIRST_LINE} " \
                      'spec/spec_helper.rb. Or start the suite with `bundle exec fast_rspec`.',
      'minitest' => "Make #{FIRST_LINE} test/test_helper.rb."
    }.freeze

    class << self
      # What to require for a gem's code.
      def feature(gem) = gem == 'simplecov-html' ? gem : gem.tr('-', '/')

      # Half of upstream's framework and half of ours would fail in ways nobody can make sense of.
      def replace_runner!
        gem = runner
        return unless gem

        @refused = true
        raise Error, runner_message(gem)
      end

      # With another gem bringing rspec-core along, which of the two `rspec` commands `bundle exec`
      # finds depends on what was installed last. Upstream's gets here while it loads the project's
      # helper. As long as that is before the first example group, ours can start over with the same
      # arguments. Not where only the files are used, without the gem: upstream's RSpec runs the
      # suites of other gems against our batteries that way.
      def take_over
        return unless File.basename($PROGRAM_NAME) == 'rspec' && runner == 'rspec-core'
        return unless Gem.loaded_specs.key?('fast_rspec')
        return unless ::RSpec.world.example_groups.empty?

        warn "fast_rspec: taking over from rspec-core's command" if ENV['FAST_RSPEC_DEBUG'] == '1'
        exec(RbConfig.ruby, File.expand_path('../../exe/rspec', __dir__), *ARGV)
      end

      # Without fast_rspec in the bundle it is none of our business.
      def warn_about_runner
        gem = runner if Gem.loaded_specs.key?('fast_rspec') && !@refused
        say(runner_message(gem)) if gem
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

      # The upstream framework that is running this suite.
      def runner
        if defined?(::RSpec::Core::Runner) && !ours?(::RSpec::Core::Runner.instance_method(:run)) then 'rspec-core'
        elsif FastRspec.upstream_minitest? && ::Minitest.class_variable_defined?(:@@installed_at_exit) &&
              ::Minitest.class_variable_get(:@@installed_at_exit)
          'minitest'
        end
      end

      def ours?(method) = method.source_location.first.start_with?(File.expand_path('..', __dir__))

      def runner_message(gem)
        "upstream #{gem} is running this suite, not fast_rspec: another gem needs it, or the Gemfile names it. " \
          "#{REMEDIES.fetch(gem)} `bundle exec fast_rspec doctor` checks the rest."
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

  Upstream.take_over
  # Not before: what starts the suite may be loaded after us, and at the end it cannot be missed.
  loaded_by = Process.pid
  at_exit { Upstream.warn_about_runner if Process.pid == loaded_by }
end
