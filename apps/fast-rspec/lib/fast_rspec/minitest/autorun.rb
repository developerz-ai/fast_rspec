# frozen_string_literal: true

require_relative '../minitest'
require_relative 'spec'
require_relative 'mock' if Minitest.legacy_api? # a separate gem since minitest 6
require_relative 'hell' if ENV['MT_HELL']

Minitest.autorun
