# frozen_string_literal: true

module Faker
  # Settings belong to the current thread, except the default locale. The thread keys are
  # upstream's: helpers written against upstream copy them between threads.
  module Config
    class << self
      attr_writer :default_locale

      def locale=(locale)
        Thread.current[:faker_config_locale] = locale
      end

      def locale
        own_locale || @default_locale || FastRspec::Batteries::Faker::Translations.current_locale
      end

      def own_locale = Thread.current[:faker_config_locale]

      def random=(random)
        Thread.current[:faker_config_random] = random
      end

      def random = Thread.current[:faker_config_random] || Random

      # Accepted for compatibility: generators always load lazily here.
      def lazy_loading=(value)
        Thread.current[:faker_lazy_loading] = value
      end

      def lazy_loading?
        from_env = ENV.fetch('FAKER_LAZY_LOAD', nil)
        from_env ? %w[true TRUE 1].include?(from_env) : Thread.current[:faker_lazy_loading] == true
      end
    end
  end
end
