# frozen_string_literal: true

require 'open3'

# In plain Ruby, where there is nothing to wire: test/integration/rails has the gems.
class WiringRegistryTest < Minitest::Test
  parallelize_me!

  LIB = File.expand_path('../../../lib', __dir__)

  STAND_IN = <<~RUBY
    require 'fast_rspec/wiring/registry'
    calls = []
    configured = false
    FastRspec::Wiring::NAMES.each_value do |name|
      wiring = Module.new
      wiring.define_singleton_method(:applies?) { name != :Devise }
      wiring.define_singleton_method(:configured_by_user?) { name == :Shoulda }
      wiring.define_singleton_method(:install!) { |frontend| calls << [name, frontend] }
      FastRspec::Wiring.const_set(name, wiring)
    end
  RUBY

  def ruby(code, env = {})
    out, status = Open3.capture2e(env, RbConfig.ruby, "-I#{LIB}", '-e', "require 'fast_rspec'\n#{code}")

    assert_predicate(status, :success?, out)
    out
  end

  def test_nothing_applies_or_loads_without_the_gems
    out = ruby(<<~RUBY)
      require 'fast_rspec/wiring/registry'
      before = $LOADED_FEATURES.size
      FastRspec::Wiring.install!(:rspec)
      puts $LOADED_FEATURES.drop(before).grep(%r{/gems/})
    RUBY

    assert_equal '', out
  end

  def test_skips_what_is_absent_or_set_up_already
    out = ruby("#{STAND_IN}FastRspec::Wiring.install!(:minitest)\nputs calls.map { |call| call.join(' ') }")

    assert_equal ['TimeHelpers minitest', 'Capybara minitest'],
                 out.lines(chomp: true)
  end

  def test_off_switches
    out = ruby(<<~RUBY, 'FAST_RSPEC_DISABLE' => 'time_helpers')
      #{STAND_IN}
      FastRspec.configuration.disable(:capybara)
      FastRspec::Wiring.install!(:rspec)
      puts calls.map(&:first)
    RUBY

    assert_equal '', out
  end
end
