# frozen_string_literal: true

module FastRspec
  module Batteries
    module Faker
      # Translations for apps without I18n, straight from the data files. An index knows where
      # each module of each locale is, so a lookup reads and parses only that slice. The data is
      # frozen and its strings are interned, so forked workers share what the parent loaded.
      #
      # Often it is a test that mentions Faker first, and it may have stubbed File.read, File.binread or
      # JSON.parse. So the files are read by way of IO and JSON::Parser, which such stubs do not reach.
      module Locales
        class MissingTranslation < ::ArgumentError
          def initialize(locale, key) = super("Translation missing: #{locale}.#{key}")
        end

        class InvalidLocale < ::ArgumentError
          def initialize(locale) = super("#{locale.inspect} is not a valid locale")
        end

        LOCK = Mutex.new
        private_constant :LOCK

        @slices = {}
        # locale => { key => value }, the fallback to :en included. Replaced, never changed: every
        # call reads it, and no engine promises lock-free reads of a hash being written to.
        @resolved = {}.freeze

        class << self
          def translate(key, locale:, **)
            locale = locale.to_sym
            value = @resolved.dig(locale, key)
            value = resolve(locale, key) if value.nil?
            value.is_a?(::String) ? value.dup : value
          end

          # Generators read the locale from Config, which the caller has set already.
          def with_locale(_locale, &) = without_enforcing(&)

          def without_enforcing
            previous = any_locale?
            Thread.current[:fast_rspec_faker_any_locale] = true
            yield
          ensure
            Thread.current[:fast_rspec_faker_any_locale] = previous
          end

          def localize(time, format)
            format = translate("time.formats.#{format}", locale: ::Faker::Config.locale) if format.is_a?(Symbol)
            time.strftime(format)
          end

          def current_locale = :en

          def missing = MissingTranslation

          # Everything in a data file, for I18n: `en` is English, `others` the rest.
          def file(name) = parse(::IO.binread("#{__dir__}/locales/#{name}.json"))

          # Loads modules ahead of use, for workers to inherit.
          def preload(locale, names)
            LOCK.synchronize { names.each { |name| slice(locale.to_sym, name) } }
          end

          private

          def any_locale? = Thread.current[:fast_rspec_faker_any_locale]

          def resolve(locale, key)
            LOCK.synchronize do
              known = index.key?(locale)
              raise InvalidLocale, locale unless known || any_locale?

              value = find(locale, key)
              value = find(:en, key) if value.nil?
              raise MissingTranslation.new(:en, key) if value.nil?

              remember(locale, key, value) if known
              value
            end
          end

          def remember(locale, key, value)
            of_locale = @resolved.fetch(locale, {}).merge(key => value).freeze
            @resolved = @resolved.merge(locale => of_locale).freeze
          end

          def find(locale, key)
            name, *path = key.to_s.delete_prefix('faker.').split('.')
            path.reduce(slice(locale, name)) do |node, segment|
              node.is_a?(Hash) ? node[segment.to_sym] : nil
            end
          end

          def slice(locale, name)
            loaded = @slices[locale] ||= {}
            loaded.fetch(name) { loaded[name] = read(locale, name) }
          end

          def read(locale, name)
            offset, length = index.dig(locale, name.to_sym)
            return unless offset

            name = locale == :en ? 'en' : 'others'
            parse(::IO.binread("#{__dir__}/locales/#{name}.json", length, offset))
          end

          # locale => { module => [byte offset, byte length] }
          def index = @index ||= file('index')

          def parse(bytes)
            ::JSON::Parser.new(bytes.force_encoding(Encoding::UTF_8), symbolize_names: true, freeze: true).parse
          end
        end
      end
    end
  end
end
