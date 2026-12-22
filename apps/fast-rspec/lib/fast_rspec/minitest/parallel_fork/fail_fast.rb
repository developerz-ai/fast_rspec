# frozen_string_literal: true

require_relative '../parallel_fork'

# No class starts after one with a failure; those already running finish.
FastRspec::MinitestPool.fail_fast = true
