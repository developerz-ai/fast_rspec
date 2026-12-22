# frozen_string_literal: true

# Upstream's Minitest 5 finds this file and loads it before a run, which is then told that ours
# should have been running it.
require_relative '../../fast_rspec/upstream'
