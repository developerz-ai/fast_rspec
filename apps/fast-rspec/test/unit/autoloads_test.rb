# frozen_string_literal: true

require 'test_helper'
require 'open3'

# What TruffleRuby's threads need loaded before they start.
class AutoloadsTest < Minitest::Test
  parallelize_me!

  LIB = File.expand_path('../../lib', __dir__)

  def test_settles_our_lazy_constants
    assert_equal "nil\n", ruby(<<~RUBY)
      require 'rspec/core'
      FastRspec::Autoloads.settle!
      p RSpec::Core::Formatters.autoload?(:ExceptionPresenter)
    RUBY
  end

  def test_leaves_files_that_would_load_a_gem_ruby_does_not_ship
    assert_equal "[false, true, true]\n", ruby(<<~RUBY)
      p %w[mocha json fast_rspec/rspec/core].map { |feature| FastRspec::Autoloads.send(:shipped?, feature) }
    RUBY
  end

  def test_loads_only_our_files_and_rubys_own
    assert_equal "[]\n", ruby(<<~RUBY)
      require 'rspec/core'
      require 'minitest'
      require 'vcr'
      require 'webmock'
      before = $LOADED_FEATURES.dup
      FastRspec::Autoloads.settle!
      # Gems Ruby ships, in whichever version the bundle holds: a gem directory or, on
      # TruffleRuby, one next to the standard library.
      shipped = lambda do |file|
        name = file[%r{/gems/([^/]+?)-\\d[^/]*/lib/}, 1] || file[%r{/lib/([^/]+)/lib/}, 1]
        name && FastRspec::Autoloads.send(:shipped?, name)
      end
      rubys = RbConfig::CONFIG.values_at('rubylibdir', 'rubyarchdir')
      p(($LOADED_FEATURES - before).reject { |file| file.start_with?(FastRspec::LIB, *rubys) || shipped.call(file) })
    RUBY
  end

  private

  def ruby(code)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', "#{LIB}/compat", '-I', LIB, '-rfast_rspec/base', '-e', code)

    assert_predicate status, :success?, err
    out
  end
end
