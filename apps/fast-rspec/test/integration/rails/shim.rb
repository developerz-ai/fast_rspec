# frozen_string_literal: true

# Loaded into every process of a sample app: puts the checkout's shims where the packaged gem's
# require_paths have them, ahead of the gems they stand for.
require 'bundler/setup'
$LOAD_PATH.unshift(File.expand_path('../../../lib/compat', __dir__))
