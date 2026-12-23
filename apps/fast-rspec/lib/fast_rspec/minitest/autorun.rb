# frozen_string_literal: true

require_relative '../minitest'
require_relative 'spec'
require_relative 'mock' # minitest 6 has it in a gem of its own; suites from 5 call Object#stub without requiring it
require_relative 'hell' if ENV['MT_HELL']

Minitest.autorun
