# frozen_string_literal: true

# Our RSpec refers to itself by upstream's require paths, so that a file is never loaded twice
# whichever way it is asked for.
compat = File.expand_path('../compat', __dir__)
$LOAD_PATH.unshift(compat) unless $LOAD_PATH.include?(compat)

require 'rspec/core'
require 'rspec/version'
