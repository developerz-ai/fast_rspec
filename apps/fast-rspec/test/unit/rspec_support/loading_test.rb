# frozen_string_literal: true

require 'test_helper'
require 'open3'
require 'rbconfig'

# Every public require path must reach our implementation and nothing of upstream's.
class RSpecLibrariesLoadingTest < Minitest::Test
  parallelize_me!

  LIB = File.expand_path('../../../lib', __dir__)
  COMPAT = File.join(LIB, 'compat')
  LIBRARIES = %w[support expectations matchers mocks].freeze

  def test_no_upstream_file_is_loaded
    paths = LIBRARIES.flat_map { |name| ["rspec/#{name}", *paths_below(name)] }
    loaded = ruby(<<~RUBY)
      require 'minitest'
      require 'minitest/spec'
      #{paths.map { |path| "require '#{path}'" }.join("\n")}
      puts $LOADED_FEATURES.grep(%r{/(rspec|diff)[/-]}).reject { |file| file.start_with?('#{LIB}/') }
    RUBY
    assert_equal '', loaded
  end

  def test_each_library_loads_alone_and_without_warnings
    LIBRARIES.each { |name| assert_equal "ok\n", ruby("require 'rspec/#{name}'; puts 'ok'") }
  end

  def test_the_object_formatter_works_on_its_own
    formatted = ruby("require 'rspec/support/object_formatter'; puts RSpec::Support::ObjectFormatter.format(BasicObject.new)")

    assert_match(/\A#<BasicObject:0x\h+>\n\z/, formatted)
  end

  def test_expectations_stay_light_until_something_fails
    loaded = ruby(<<~RUBY)
      require 'rspec/expectations'
      Class.new { include RSpec::Matchers }.new.instance_exec do
        expect(1).to eq(1)
        expect([1, 2]).to include(2)
      end
      puts $LOADED_FEATURES.grep(%r{support/differ|/pp\\.rb|ripper|/erb|optparse})
    RUBY
    assert_equal '', loaded
  end

  def test_the_caller_is_the_first_line_outside_of_our_files
    output = ruby(<<~RUBY)
      require 'rspec/support/caller_filter'
      def skipping(count) = RSpec::CallerFilter.first_non_rspec_line(count)
      puts RSpec::CallerFilter.first_non_rspec_line
      puts skipping(3)
      puts skipping(4)
    RUBY

    assert_equal %w[-e:3 -e:2 -e:5], output.scan(/^-e:\d+/)
  end

  def test_a_method_handle_is_nil_only_if_the_object_has_none_either
    handles = ruby(<<~RUBY).lines(chomp: true)
      require 'rspec/support'
      proxy = Class.new { def method(name) = name == :there ? 1.method(:succ) : super }.new
      puts RSpec::Support.method_handle_if_any(proxy, :there).call
      p RSpec::Support.method_handle_if_any(proxy, :missing)
      begin
        RSpec::Support.method_handle_for(proxy, :missing)
      rescue NameError => e
        p e.name
      end
    RUBY

    assert_equal %w[2 nil :missing], handles
  end

  private

  # The integrations need the framework they integrate with.
  def paths_below(name)
    Dir.glob("rspec/#{name}/**/*.rb", base: COMPAT).map { |file| file.delete_suffix('.rb') }
  end

  def ruby(code)
    output, status = Open3.capture2e(RbConfig.ruby, '-w', "-I#{COMPAT}", "-I#{LIB}", '-e', code)

    assert_predicate status, :success?, output
    output
  end
end
