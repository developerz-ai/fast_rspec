# frozen_string_literal: true

module FastRspec
  module Batteries
    module Faker
      # Serves translations through the app's I18n. We never load I18n ourselves; once the app
      # has, our locale files join its load path and I18n decides what wins.
      module I18nBridge
        LOCK = Mutex.new
        DATA = %w[en others].freeze
        private_constant :LOCK, :DATA

        class << self
          def attached? = @attached || (loaded? && attach_before_loaded_files)

          # At `require 'faker'`. Files that are on the load path by then lose against upstream's, later
          # ones win. Those of a Rails app are later, as it is Bundler.require that loads upstream's. Ours
          # may load long after, at the first mention or at a `require 'faker'` in a helper, which finds
          # upstream's loaded. That a project had `require: false` in its Gemfile we cannot know.
          def attach_at_require
            return unless loaded?

            defined?(::Rails::Railtie) ? attach_before_loaded_files : attach { ::I18n.load_path += files }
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

          # They get the words from Locales. The JSON files themselves I18n would read with File.read.
          def files = DATA.map { |name| "#{__dir__}/locales/#{name}.rb" }

          # ActiveSupport registers an autoload for I18n; the app has it only once that ran.
          def loaded?
            defined?(::I18n) && !Object.autoload?(:I18n) && ::I18n.respond_to?(:load_path)
          end

          # I18n arrived after us, so the app's files are on the load path already: ours go in
          # front of them. A backend that has loaded already holds the app's files and what it put
          # in with `store_translations`; ours only fill the gaps, as they would have loaded first.
          def attach_before_loaded_files
            attach do
              ::I18n.load_path.unshift(*files)
              ::I18n.config.clear_available_locales_set
              backend = ::I18n.backend
              load_under_live(backend) unless backend.respond_to?(:initialized?) && !backend.initialized?
            end
          end

          def load_under_live(backend)
            live = backend.respond_to?(:translations) ? backend.translations : {}
            DATA.each do |name|
              Locales.file(name).each do |locale, data|
                backend.store_translations(locale, under(data, (live[locale] if live.key?(locale))))
              end
            end
          end

          def under(ours, theirs)
            return ours if theirs.nil?
            return theirs unless ours.is_a?(Hash) && theirs.is_a?(Hash)

            ours.merge(theirs) { |_key, mine, other| under(mine, other) }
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
