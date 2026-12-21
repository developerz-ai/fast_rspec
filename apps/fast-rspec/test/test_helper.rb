# frozen_string_literal: true

# The suite runs on the gem's own Minitest and runner. `rake test` first makes sure that a
# failing test still fails (test/canary), which a broken Minitest could not be trusted to tell.
$LOAD_PATH.unshift File.expand_path('../lib', __dir__)
require 'fast_rspec'
require 'minitest/autorun'
