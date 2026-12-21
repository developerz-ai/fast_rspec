# frozen_string_literal: true

# Upstream require path → FastRspec's own implementation. See docs/idea/02-architecture.md.
# Our pool stops on the first Ctrl-C and kills on the second without being asked to.
require 'fast_rspec/minitest/parallel_fork'
