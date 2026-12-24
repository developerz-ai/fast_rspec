# frozen_string_literal: true

# Upstream's Minitest 5 finds this file and loads it before a run, which is then told that ours
# should have been running it. With every test loaded it is late to start over. In a project without
# fast_rspec, which only has the gem directory in common with others, nobody has to be told.
return unless Gem.loaded_specs.key?('fast_rspec')

module FastRspec
  module Upstream
    TESTS_LOADED = true
  end
end

require_relative '../../fast_rspec/upstream'
