# frozen_string_literal: true

module FastRspec
  module Batteries
    module Faker
      # Zero-config Faker for parallel runs: values that are repeatable per worker but differ
      # between workers, and locale data loaded once, before the fork.
      module Wiring
        KEY = :faker
        # The generator `seed_thread` gave a thread. A reproduction command does that to the main one.
        OURS = :fast_rspec_faker_random
        # What names, addresses, emails and texts are made of.
        COMMON_MODULES = %w[name internet lorem address company phone_number cell_phone separator].freeze
        private_constant :KEY, :OURS, :COMMON_MODULES

        module_function

        def applies? = !defined?(::Faker).nil?

        # Whoever sets a random generator has decided how Faker is seeded.
        def configured_by_user?
          return false unless loaded?

          random = Thread.main[:faker_config_random]
          !random.nil? && !random.equal?(Thread.main[OURS])
        end

        def seed_thread(seed)
          Thread.current[OURS] = ::Faker::Config.random = Random.new(seed) unless configured_by_user?
        end

        # Call it after the test helpers loaded.
        def install!(seed: FastRspec.configuration.seed || Random.seed)
          load_generators if applies? && FastRspec.configuration.pool == :thread
          locale = ::Faker::Config.own_locale if loaded?
          copies = copies_of(Thread.main[:faker_config_random]) if configured_by_user?
          Runner::Hooks.on(:before_fork, KEY) { preload }
          Runner::Hooks.on(:worker_boot, KEY) { |id| boot_worker(id, seed + id, locale, copies) if applies? }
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
        def boot_worker(id, seed, locale, copies)
          if Thread.current == Thread.main
            srand(seed) unless copies
            return
          end

          ::Faker::Config.random = copies ? copies.call(id) : Random.new(seed)
          ::Faker::Config.default_locale = locale if locale
        end

        # A duplicate in the generator's current state where #dup copies it. Where it does not, a
        # generator seeded from one draw of the user's, taken when the first thread asks, plus the
        # worker id.
        def copies_of(random)
          return ->(_id) { random.dup } if dup_copies_state?(random)

          lock = Mutex.new
          base = nil
          ->(id) { Random.new(lock.synchronize { base ||= random.rand(1 << 64) } + id) }
        end

        # TruffleRuby's Random#dup shares the original's state.
        def dup_copies_state?(random)
          return true unless random.is_a?(Random)

          original = Random.new(1)
          original.dup.rand
          original.rand == Random.new(1).rand
        end

        private_class_method :loaded?, :load_generators, :preload, :boot_worker, :copies_of, :dup_copies_state?
      end
    end
  end
end
