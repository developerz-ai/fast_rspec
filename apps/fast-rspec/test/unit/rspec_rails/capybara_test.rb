# frozen_string_literal: true

require 'tmpdir'
require_relative '../support/ruby_command'

# With a stand-in for the gem, in a process of its own: test/integration/rails has the real one.
class RspecRailsCapybaraTest < Minitest::Test
  parallelize_me!

  LIB = File.expand_path('../../../lib', __dir__)
  SCRIPT = <<~RUBY
    require 'rspec/core'
    Gem.loaded_specs['capybara'] = Gem::Specification.new('capybara', '3.40')
    RSpec.configuration.define_singleton_method(:include) { |mixin, type:| puts("\#{type}: \#{mixin}") }
    require 'fast_rspec/rspec/rails/vendor/capybara'
  RUBY
  MATCHERS = "module Capybara\n  module RSpecMatchers; end\nend\n"
  MATCHERS_BY_TYPE = %w[feature system view helper mailer controller]
                     .map { |type| "#{type}: Capybara::RSpecMatchers\n" }.join

  def test_specs_that_render_pages_get_its_methods
    dsl = "module Capybara\n  module DSL; end\nend\n"

    assert_equal "feature: Capybara::DSL\nsystem: Capybara::DSL\n#{MATCHERS_BY_TYPE}",
                 included({ 'rspec' => MATCHERS, 'rails' => dsl })
  end

  # The rails_helper of Discourse does this unless there are system specs to run.
  def test_a_suite_keeps_it_out_by_marking_its_files_as_loaded
    marked = "$LOADED_FEATURES.push(*Dir[File.realpath('capybara') + '/*.rb'])"

    assert_equal '', included({ 'rspec' => MATCHERS, 'rails' => '' }, before: marked)
  end

  def test_what_cannot_load_is_left_out_as_with_rspec_rails
    files = { 'rspec' => MATCHERS, 'rails' => "require 'a_library_that_is_not_there'" }

    assert_equal MATCHERS_BY_TYPE, included(files)
    assert_equal "fast_rspec: capybara/rails is left out: cannot load such file -- a_library_that_is_not_there\n",
                 included(files, stream: 1, env: { 'FAST_RSPEC_DEBUG' => '1' }).lines.grep(/capybara/).join
  end

  private

  def included(files, before: '', stream: 0, env: {})
    Dir.mktmpdir do |dir|
      Dir.mkdir("#{dir}/capybara")
      files.each { |name, code| File.write("#{dir}/capybara/#{name}.rb", code) }
      File.write("#{dir}/script.rb", "#{before}\n#{SCRIPT}")
      *streams, status = RubyCommand.capture(env, "-I#{LIB}/compat", "-I#{LIB}", "-I#{dir}", 'script.rb', chdir: dir)

      assert_predicate status, :success?, streams.join
      streams[stream]
    end
  end
end
