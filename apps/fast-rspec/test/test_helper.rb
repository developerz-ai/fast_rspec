# frozen_string_literal: true

# The suite runs on the gem's own Minitest and runner. `rake test` first makes sure that a
# failing test still fails (test/canary), which a broken Minitest could not be trusted to tell.
$LOAD_PATH.unshift File.expand_path('../lib', __dir__)
require 'fast_rspec'
require 'minitest/autorun'

# Most tests start Rubies, which need nothing from our bundle. RUBYOPT, or else RubyGems by way of
# the other variable, would load Bundler in each of them first, for a third more of its CPU time.
%w[RUBYOPT BUNDLER_SETUP].each { |name| ENV.delete(name) }

# Nor is what they run any business of this user's caches.
ENV['XDG_CACHE_HOME'] = File::NULL
