# frozen_string_literal: true

require_relative '../minitest'

Minitest.load_plugins
Minitest.load(:pride) unless Minitest.extensions.include?('pride')
Minitest::PrideIO.pride!
