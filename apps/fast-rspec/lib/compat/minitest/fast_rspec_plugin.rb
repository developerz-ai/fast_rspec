# frozen_string_literal: true

# Upstream's Minitest 5 finds this file and loads it before a run, which is then told that ours
# should have been running it. With every test loaded it is late to start over.
module FastRspec
  module Upstream
    TESTS_LOADED = true
  end
end

require_relative '../../fast_rspec/upstream'
