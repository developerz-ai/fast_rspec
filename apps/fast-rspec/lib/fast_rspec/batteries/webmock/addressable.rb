# frozen_string_literal: true

# Specs written against upstream WebMock use Addressable::Template and Addressable::URI without
# requiring them, because WebMock loaded the addressable gem. We do not need it, so the constants
# resolve on first use: to the real gem when the bundle has it, else to our URI classes.
if Object.const_defined?(:Addressable)
  # Something loaded a part of the gem; `Addressable::Template` has to work as well.
  require 'fast_rspec/batteries/webmock/addressable_gem' if Gem.loaded_specs.key?('addressable')
else
  source = Gem.loaded_specs.key?('addressable') ? 'addressable_gem' : 'addressable_fallback'
  Object.autoload(:Addressable, "fast_rspec/batteries/webmock/#{source}")
end
