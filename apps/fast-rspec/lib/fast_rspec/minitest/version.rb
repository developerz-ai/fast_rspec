# frozen_string_literal: true

module Minitest
  # minitest 5 and 6 disagree on assertion strictness, plugin loading and option names, and
  # Rails branches on this constant. The app's own bundle says which one its suite was written
  # for; with no minitest in the bundle there is nothing to stay behind for.
  locked = Gem.loaded_specs['minitest']&.version if defined?(Gem)

  VERSION = locked && locked.segments.first < 6 ? '5.27.0' : '6.1.0'

  # True when the app expects minitest 5 behaviour.
  LEGACY_API = VERSION.start_with?('5')
  private_constant :LEGACY_API

  def self.legacy_api? = LEGACY_API
end
