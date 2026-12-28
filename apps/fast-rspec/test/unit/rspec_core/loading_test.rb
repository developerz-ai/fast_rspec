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

  # Nothing has loaded the formatter that raises it while spec files are read.
  def test_a_spec_file_can_name_the_error_for_deprecations
    result = run_spec(<<~RUBY)
      ERROR = RSpec::Core::DeprecationError
      RSpec.configure(&:raise_errors_for_deprecations!)
      RSpec.describe('g') { it('a') { expect { RSpec.deprecate('b') }.to raise_error(ERROR) } }
    RUBY

    assert_equal 0, result.status, result.out
  end

  def test_loading_does_not_pull_in_slow_libraries
    script = "require 'rspec/core'; puts $LOADED_FEATURES.grep(%r{/(erb|optparse|pp|socket|tempfile|json)\\.rb})"
    out, = Open3.capture2e({ 'RUBYOPT' => nil }, RbConfig.ruby, "-I#{LIB}/compat", "-I#{LIB}", '-e', script)

    assert_equal '', out
  end

  # Loading a file that is not used takes longer than running a small spec.
  def test_a_passing_run_loads_only_what_it_uses
    with_specs('spec/a_spec.rb' => <<~RUBY) do |dir|
      at_exit do
        names = $LOADED_FEATURES.map { |file| File.basename(file, '.*') }
        warn names & %w[optparse sections stringio invocations procsy base_bisect_formatter printers streams
                        file_selection method_signature proxy message_expectation error_generator test_double has]
      end
      RSpec.describe('x') { it('y') { expect(1).to eq 1 } }
    RUBY
      result = rspec(dir)

      assert_equal '', result.err
      assert_equal 0, result.status
    end
  end

  # Used by suites that never required it, as rspec-core does.
  def test_stringio_is_there_without_a_require
    assert_equal 0, run_spec("RSpec.describe('x') { it('y') { StringIO.new('a').read } }").status
  end
end
