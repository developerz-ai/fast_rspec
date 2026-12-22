# frozen_string_literal: true

module FastRspec
  module Batteries
    module FactoryBot
      # What the project's files say about FactoryBot. Its gems have left the Gemfile, and a directory
      # called spec/factories may hold anything.
      module Project
        DEFINITIONS = '{factories,{test,spec}/factories}{,/**/*}.rb'
        HELPERS = '{{spec,test}/{*,support/**/*},features/support/**/*}.rb'
        SETTINGS = ['{,{spec,test}/dummy/}config/{application,{environments,initializers}/*}.rb',
                    '{,{components,engines,gems,packs}/*/}lib/{*,*/*}/engine.rb'].freeze

        MENTION = /^[^#\n]*factory_?bot/i
        FINDS_DEFINITIONS = /^[^#\n]*\bFactoryBot\.find_definitions\b/
        RAILS_SETTINGS = /^[^#\n]*(?:\bconfig\.factory_bot\b|\bFactoryBotRails\b)/

        class << self
          def uses_it? = [DEFINITIONS, HELPERS, SETTINGS].any? { |files| any?(files, MENTION) }

          # Whether it had factory_bot_rails, which loads the definitions while the app boots. Loading
          # them again is an error, so a suite that finds them itself had factory_bot alone.
          def uses_rails_gem?
            return true if Detect.gem?('factory_bot_rails') || any?(SETTINGS, RAILS_SETTINGS)

            uses_it? && !any?(HELPERS, FINDS_DEFINITIONS)
          end

          private

          def any?(files, pattern)
            Dir.glob(files).any? { |file| File.file?(file) && File.binread(file).match?(pattern) }
          end
        end
      end
    end
  end
end
