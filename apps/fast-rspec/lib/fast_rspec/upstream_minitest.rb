# frozen_string_literal: true

module FastRspec
  # Apart from base.rb, which changes the load path: Minitest 5 loads our plugin files into
  # upstream's own Minitest too, and they have to ask first.
  class << self
    # Our Minitest is told from upstream's by a method only it has.
    def upstream_minitest? = defined?(::Minitest::Runnable) && !::Minitest.respond_to?(:legacy_api?)
  end
end
