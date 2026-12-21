# frozen_string_literal: true

module FastRspec
  module Batteries
    module Faker
      # Serves translations through the app's I18n. We never load I18n ourselves; once the app
      # has, our locale files join its load path and I18n decides what wins.
      module I18nBridge
        LOCK = Mutex.new
        private_constant :LOCK

        class << self
          def attached? = @attached || (loaded? && attach_before_loaded_files)

          # At `require 'faker'`, like upstream: files the app adds later override ours.
          def attach_after_loaded_files
            attach { ::I18n.load_path += files } if loaded?
          end

          def translate(*, **options)
            ::I18n.translate(*, **options, raise: true)
          rescue ::I18n::MissingTranslationData
            without_enforcing { ::I18n.translate(*, **options, locale: :en, raise: true) }
          end

          def with_locale(locale, &)
            without_enforcing { ::I18n.with_locale(locale, &) }
          end

          def without_enforcing
            enforced = ::I18n.enforce_available_locales
            ::I18n.enforce_available_locales = false
            yield
          ensure
            ::I18n.enforce_available_locales = enforced
          end

          def localize(time, format) = ::I18n.localize(time, format: format)

          def current_locale
            locale = ::I18n.locale
            # The first check is a set lookup; the list is built anew on each call.
            return locale if ::I18n.locale_available?(locale)

            available = ::I18n.available_locales
            available.include?(locale) ? locale : available.first
          end

          def missing = ::I18n::MissingTranslationData

          private

          def files = %w[en others].map { |name| "#{__dir__}/locales/#{name}.json" }

          # ActiveSupport registers an autoload for I18n; the app has it only once that ran.
          def loaded?
            defined?(::I18n) && !Object.autoload?(:I18n) && ::I18n.respond_to?(:load_path)
          end

          # I18n arrived after us, so the app's files are on the load path already: ours go in
          # front of them. Loading over the live translations instead of resetting them keeps
          # what the app put in with `store_translations`.
          def attach_before_loaded_files
            attach do
              ::I18n.load_path.unshift(*files)
              ::I18n.config.clear_available_locales_set
              backend = ::I18n.backend
              backend.load_translations unless backend.respond_to?(:initialized?) && !backend.initialized?
            end
          end

          def attach
            LOCK.synchronize do
              yield unless @attached
              @attached = true
            end
          end
        end
      end
    end
  end
end
