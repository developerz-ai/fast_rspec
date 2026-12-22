# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/render/pure_ruby'

# Every C fast path has a pure-Ruby twin; this is where they are held equal.
class RenderParityTest < Minitest::Test
  BUILT = File.expand_path("../../lib/fast_rspec/fast_rspec.#{RbConfig::CONFIG['DLEXT']}", __dir__)

  # A built extension that fails to load would leave every run on the twin, unnoticed.
  def test_uses_the_built_extension_unless_it_is_disabled
    native = RUBY_ENGINE == 'ruby' && ENV['FAST_RSPEC_DISABLE_EXT'] != '1' && File.exist?(BUILT)

    assert_equal native ? 'native' : 'pure_ruby', FastRspec::Render::IMPL.engine
  end
end
