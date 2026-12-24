# frozen_string_literal: true

require_relative '../../fast_rspec/upstream_minitest'

# Minitest 5 loads every file of this name it finds, upstream's own Minitest included, which must
# get neither our load path nor coverage.
return if FastRspec.leaves_plugin_to_upstream?(__FILE__)

require 'fast_rspec/base'
require 'fast_rspec/batteries/simplecov/minitest_plugin'
