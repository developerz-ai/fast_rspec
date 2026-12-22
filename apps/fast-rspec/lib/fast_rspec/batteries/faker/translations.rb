# frozen_string_literal: true

require_relative 'locales'
require_relative 'i18n_bridge'
require_relative 'checksums'
require_relative 'regexify'
require_relative 'spaced_words'
require_relative 'template'

module FastRspec
  module Batteries
    module Faker
      autoload :Wiring, "#{__dir__}/wiring.rb"

      # Where generators get their data: I18n when the app has it loaded, so its translations and
      # overrides win, and our own locale files otherwise.
      module Translations
        class << self
          def translate(...) = source.translate(...)

          def with_locale(...) = source.with_locale(...)

          def without_enforcing(&) = source.without_enforcing(&)

          def localize(...) = source.localize(...)

          def current_locale = source.current_locale

          # The error a missing key raises; written for `rescue Translations.missing`.
          def missing = source.missing

          private

          def source = I18nBridge.attached? ? I18nBridge : Locales
        end
      end
    end
  end
end
