# frozen_string_literal: true

# Stands in for the upstream checkout's lib/faker.rb during the oracle run (see `run`). I18n
# comes first because the suite takes it for granted: upstream's faker loads it.
require 'i18n'
$LOAD_PATH.unshift(File.join(ENV.fetch('FAST_RSPEC_ROOT'), 'lib/compat'))
require 'faker'

at_exit do
  upstream = $LOADED_FEATURES.grep(%r{/faker(-[\d.]+)?/lib/})
  abort "upstream faker files were loaded: #{upstream.first(5).join(', ')}" if upstream.any?
end
