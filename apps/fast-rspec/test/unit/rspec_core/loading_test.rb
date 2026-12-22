# frozen_string_literal: true

require 'test_helper'
require_relative 'support/command'

class RSpecCoreLoadingTest < Minitest::Test
  include RSpecCore::Command

  LIB = File.join(RSpecCore::Command::ROOT, 'lib')

  def test_no_file_of_an_installed_rspec_is_loaded
    result = run_spec(<<~RUBY)
      at_exit { warn $LOADED_FEATURES.grep(%r{/rspec[^/]*/lib/}).grep_v(/\\A\#{Regexp.escape('#{LIB}')}/) }
      RSpec.describe('x') { it('y') { expect(double(a: 1).a).to eq 1 } }
    RUBY
    assert_equal '', result.err.strip
    assert_equal 0, result.status
  end

  def test_every_public_require_path_loads_from_our_files
    paths = Dir.glob('rspec/core/**/*.rb', base: File.join(LIB, 'compat'))

    assert_operator paths.size, :>, 50
    # These need a library that the user has to have installed.
    optional = %r{adapters/(rr|mocha|flexmock)|test_unit|minitest_assert|drb|bisect/(server|shell_runner)|rake}
    script = "require 'rspec/core'\n#{paths.grep_v(optional).map { |path| "require '#{path}'\n" }.join}"
    out, status = Open3.capture2e({ 'RUBYOPT' => nil }, RbConfig.ruby, '-w', "-I#{LIB}/compat", "-I#{LIB}", '-e',
                                  script)

    assert_equal '', out
    assert_predicate status, :success?
  end

  def test_loading_does_not_pull_in_slow_libraries
    script = "require 'rspec/core'; puts $LOADED_FEATURES.grep(%r{/(erb|optparse|pp|socket|tempfile|json)\\.rb})"
    out, = Open3.capture2e({ 'RUBYOPT' => nil }, RbConfig.ruby, "-I#{LIB}/compat", "-I#{LIB}", '-e', script)

    assert_equal '', out
  end
end
