# frozen_string_literal: true

# The suite runs on the gem's own Minitest and runner. `rake test` first makes sure that a
# failing test still fails (test/canary), which a broken Minitest could not be trusted to tell.
$LOAD_PATH.unshift File.expand_path('../lib', __dir__)
require 'fast_rspec'
require 'minitest/autorun'

# Most tests start Rubies, which need nothing from our bundle. RUBYOPT, or else RubyGems by way of
# the other variable, would load Bundler in each of them first, for a third more of its CPU time.
%w[RUBYOPT BUNDLER_SETUP].each { |name| ENV.delete(name) }

# A commit may start `git maintenance` in the background, whose files come and go while a test copies or removes
# the repository it has made.
ENV.update('GIT_CONFIG_COUNT' => '1', 'GIT_CONFIG_KEY_0' => 'maintenance.auto', 'GIT_CONFIG_VALUE_0' => 'false')

# Nor is what they run any business of this user's caches.
ENV['XDG_CACHE_HOME'] = File::NULL
