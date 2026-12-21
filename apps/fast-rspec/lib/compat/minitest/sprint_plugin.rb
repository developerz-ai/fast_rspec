# frozen_string_literal: true

require 'fast_rspec/base'

# Minitest 5 loads every file of this name it finds, upstream's own Minitest included.
require 'fast_rspec/minitest/sprint_plugin' unless FastRspec.upstream_minitest?
