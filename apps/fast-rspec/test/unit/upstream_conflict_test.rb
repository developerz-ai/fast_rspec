# frozen_string_literal: true

require 'test_helper'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# What happens where an upstream gem is still in the bundle.
class UpstreamConflictTest < Minitest::Test
  ROOT = File.expand_path('../..', __dir__)
  PATHS = ["-I#{ROOT}/lib/compat", "-I#{ROOT}/lib"].freeze

  # A gem such as rspec-its brings rspec-core along, which Bundler may put ahead of us.
  def test_the_rspec_command_is_ours_whatever_comes_first_on_the_load_path
    with_upstream('rspec/core.rb' => "abort 'upstream'") do |dir|
      out, status = Open3.capture2e(RbConfig.ruby, *PATHS, "-I#{dir}", "#{ROOT}/exe/rspec", '--version')

      assert_predicate status, :success?, out
    end
  end

  def test_a_run_under_upstreams_rspec_is_refused_with_a_reason
    upstream = 'module RSpec; module Core; class Runner; def run = nil; end; end; end'
    with_upstream('upstream.rb' => upstream) do |dir|
      out, status = Open3.capture2e(RbConfig.ruby, *PATHS, "-I#{dir}", '-rupstream', '-e', "require 'fast_rspec'")

      refute_predicate status, :success?
      assert_includes out, 'bundle binstubs fast_rspec --force'
    end
  end

  # Minitest 5 finds and loads our plugin files; they must not bring our Minitest in on top.
  def test_plugins_keep_out_of_upstreams_minitest
    upstream = 'module Minitest; VERSION = "5.27.0"; class Runnable; end; end'
    with_upstream('upstream.rb' => upstream) do |dir|
      script = "Dir['#{ROOT}/lib/compat/minitest/*_plugin.rb'].each { |file| require file }; p Minitest.constants.sort"
      out, = Open3.capture2e(RbConfig.ruby, *PATHS, "-I#{dir}", '-rupstream', '-e', script)

      assert_equal "[:Runnable, :VERSION]\n", out
    end
  end

  # Nor our load path, where a later `require 'rspec/core'` would find ours.
  def test_plugins_leave_the_load_path_of_upstreams_minitest_alone
    upstream = 'module Minitest; VERSION = "5.27.0"; class Runnable; end; end'
    with_upstream('upstream.rb' => upstream) do |dir|
      script = "before = $LOAD_PATH.dup\n" \
               "Dir['#{ROOT}/lib/compat/minitest/*_plugin.rb'].each { |file| require file }\n" \
               'p [$LOAD_PATH == before, defined?(FastRspec::Batteries)]'
      out, = Open3.capture2e(RbConfig.ruby, "-I#{dir}", '-rupstream', '-e', script)

      assert_equal "[true, nil]\n", out
    end
  end

  private

  def with_upstream(files)
    Dir.mktmpdir do |dir|
      files.each do |name, content|
        FileUtils.mkdir_p(File.dirname("#{dir}/#{name}"))
        File.write("#{dir}/#{name}", content)
      end
      yield dir
    end
  end
end
