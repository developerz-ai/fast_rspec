# frozen_string_literal: true

require_relative '../minitest'

Minitest.load_plugins
Minitest.load_by_name(:pride) unless Minitest.extensions.include?('pride')
Minitest::PrideIO.pride!
