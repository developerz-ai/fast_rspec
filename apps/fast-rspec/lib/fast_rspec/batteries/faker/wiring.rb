# frozen_string_literal: true

module FastRspec
  module Batteries
    module Faker
      # Zero-config Faker for parallel runs: values that are repeatable per worker but differ
      # between workers, and locale data loaded once, before the fork.
      module Wiring
        KEY = :faker
        # What names, addresses, emails and texts are made of.
        COMMON_MODULES = %w[name internet lorem address company phone_number cell_phone separator].freeze
        private_constant :KEY, :COMMON_MODULES

        module_function

        def applies? = !defined?(::Faker).nil?

        # Whoever sets a random generator has decided how Faker is seeded.
        def configured_by_user? = loaded? && !Thread.main[:faker_config_random].nil?

        # Call it after the test helpers loaded.
        def install!(seed: FastRspec.configuration.seed || Random.seed)
          load_generators if applies? && FastRspec.configuration.pool == :thread
          locale = ::Faker::Config.own_locale if loaded?
          random = Thread.main[:faker_config_random] if configured_by_user?
          Runner::Hooks.on(:before_fork, KEY) { preload }
          Runner::Hooks.on(:worker_boot, KEY) { |id| boot_worker(seed + id, locale, random) if applies? }
        end

        # Not an autoload that nothing has touched yet.
        def loaded? = applies? && !Object.autoload?(:Faker)

        # TruffleRuby 34 lets a thread see an autoloaded class before its body has run, so nothing
        # is left to load once there are several threads.
        def load_generators
          ::Faker.constants.each { |name| ::Faker.const_get(name) }
          ::Object.const_get(:PositionalGenerator)
        end

        def preload
          return unless loaded?
          return ::I18n.eager_load! if I18nBridge.attached?

          [:en, ::Faker::Config.locale].uniq.each { |locale| Locales.preload(locale, COMMON_MODULES) }
        end

        # A forked worker has Ruby's default generator to itself. Seeding that, rather than giving
        # Faker its own, keeps `srand(42)` in a test in control of what Faker returns. Threads
        # share the default one and start without the main thread's settings; a generator the
        # user set reaches each of them as a copy of its own.
        def boot_worker(seed, locale, random)
          if Thread.current == Thread.main
            srand(seed) unless random
            return
          end

          ::Faker::Config.random = random ? copy(random) : Random.new(seed)
          ::Faker::Config.default_locale = locale if locale
        end

        # TruffleRuby's Random#dup shares the original's state, so a Random starts over from its seed.
        def copy(random) = random.is_a?(Random) ? Random.new(random.seed) : random.dup

        private_class_method :loaded?, :load_generators, :preload, :boot_worker, :copy
      end
    end
  end
end
