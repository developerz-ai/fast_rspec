# frozen_string_literal: true

module FastRspec
  # The gems rebuilt here. Their constants load when first mentioned. Their defaults are set up
  # once the suite is loaded, by when whatever the project configured itself is there to see: a
  # wiring's `install!` leaves that alone.
  #
  # A wiring answers `applies?` (pure detection), `configured_by_user?` and `install!`, which may be
  # called more than once. FAST_RSPEC_DISABLE=faker,vcr turns single ones off.
  module Batteries
    autoload :DatabaseCleaner, 'fast_rspec/batteries/database_cleaner/wiring'
    autoload :FactoryBot,      'fast_rspec/batteries/factory_bot/wiring'
    autoload :Faker,           'fast_rspec/batteries/faker/wiring'
    autoload :SimpleCov,       'fast_rspec/batteries/simplecov/internals'
    autoload :VCR,             'fast_rspec/batteries/vcr/wiring'
    autoload :WebMock,         'fast_rspec/batteries/webmock/wiring'

    # VCR hooks into WebMock, so it goes first.
    NAMES = { factory_bot: :FactoryBot, faker: :Faker, vcr: :VCR, webmock: :WebMock,
              database_cleaner: :DatabaseCleaner }.freeze

    REQUIRE_PATHS = { Faker: 'faker', FactoryBot: 'factory_bot', WebMock: 'webmock', VCR: 'vcr',
                      DatabaseCleaner: 'database_cleaner', SimpleCov: 'simplecov' }.freeze
    LIB = File.expand_path('..', __dir__)
    private_constant :LIB
    # Of a project that has it, factory_bot_rails is there from the start: see RailsBatteries.
    RAILS_REQUIRE_PATHS = REQUIRE_PATHS.merge(DatabaseCleaner: 'database_cleaner/active_record').freeze

    # With the upstream gems Bundler.require loads each of them, so test helpers mention `FactoryBot`
    # or `VCR` without requiring it. Not `autoload`: with that `defined?(VCR)` would hold for
    # suites that never use it, and a helper requiring 'webmock/rspec' first would find the
    # constant half loaded.
    #
    # A thread that finds another one loading the file waits, and its `require` returns false.
    module Lookup
      def const_missing(name)
        path = Batteries.require_path(name)
        return super unless path

        require(path)
        Object.const_defined?(name, false) ? Object.const_get(name, false) : super
      end
    end

    # `module Faker` in a helper, or in a gem that adds to WebMock, asks nobody: Ruby makes an empty module, and a
    # `class Bank` in it would not be the one of the gem. Before the first line in it runs, the rest is loaded.
    # SimpleCov is not among the names, and most Gemfiles have it with `require: false`.
    module Reopening
      private

      def const_added(name)
        super
        battery = NAMES.key(name)
        Batteries.complete(battery, name, caller_locations(1, 1).first) if battery
      end
    end

    class << self
      def expose_constants
        ::Module.prepend(Lookup)
        ::Object.singleton_class.prepend(Reopening)
      end

      # Not what is made by our own files, or by those of upstream's gem, nor a class of the app or what it has
      # under an autoload. That one comes by twice: as it is registered, and as its file makes the module.
      def complete(battery, constant, origin)
        return if origin.path.start_with?(LIB) || Gem.loaded_specs.key?(Upstream::BATTERIES.fetch(battery))

        (@autoloads ||= []) << constant if origin.base_label == 'autoload'
        return if @autoloads&.include?(constant) || !Object.const_get(constant).instance_of?(Module)

        path = require_path(constant)
        require(path) if path
      end

      def require_path(constant)
        paths = Detect.rails? ? RAILS_REQUIRE_PATHS : REQUIRE_PATHS
        paths[constant] unless FastRspec.configuration.disabled?(NAMES.key(constant) || :simplecov)
      end

      # Coverage only counts files loaded after it starts, so it cannot wait for `install!`.
      def start_coverage
        wire(:simplecov, SimpleCov::Wiring) unless Upstream.loaded_batteries.include?(:simplecov)
      end

      # Before the first file of the suite; `frontend` is :rspec or :minitest.
      def prepare(frontend)
        FastRspec.configuration.review_environment
        return if FastRspec.configuration.disabled?(:factory_bot) || !FactoryBot::Wiring.applies?

        FactoryBot::Wiring.include_syntax(frontend)
      end

      # After the last one; `seed` is the suite's.
      def install!(seed:)
        config = FastRspec.configuration
        config.seed = seed
        FastRspec.debug { Runner::Headcount.one(config) } if config.workers < 2
        Isolation.install!
        foreign = Upstream.loaded_batteries.reject { |name| config.disabled?(name) }
        Upstream.warn_about_batteries(foreign) if foreign.any?
        NAMES.except(*foreign).each { |name, constant| wire(name, const_get(constant)::Wiring) }
        Wiring::Capybara.isolate_workers if defined?(::Capybara) && !config.disabled?(:capybara)
      end

      # Threads share Ruby's own generator, but Faker can have one per thread.
      def seed_thread(seed) = defined?(::Faker) && Faker::Wiring.seed_thread(seed)

      private

      def wire(name, wiring)
        return if FastRspec.configuration.disabled?(name) || !wiring.applies?

        own = wiring.configured_by_user?
        wiring.install!
        FastRspec.debug { "#{name}: #{own ? "the project's own configuration" : 'configured'}" } if in_use?(name)
      end

      # Some are set up for whatever a test may be the first to mention.
      def in_use?(name)
        constant = NAMES.fetch(name, :SimpleCov)
        Object.const_defined?(constant, false) && !Object.autoload?(constant, false)
      end
    end
  end
end
