# frozen_string_literal: true

require 'bundler'
require 'fileutils'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# Projects with an upstream gem in their bundle, or what passes for one.
module UpstreamBundles
  ROOT = File.expand_path('../../../..', __dir__)
  PATHS = ["-I#{ROOT}/lib/compat", "-I#{ROOT}/lib"].freeze
  RUNNING_MINITEST = <<~RUBY
    module Minitest
      VERSION = '5.27.0'
      @@installed_at_exit = true
      class Runnable; end
      class << self; attr_accessor :seed; end
    end
  RUBY

  UPSTREAMS_RSPEC = <<~RUBY
    module RSpec
      def self.world = @world ||= Struct.new(:example_groups).new([])
      module Core
        class Runner
          def self.installed_at_exit? = @installed == true
          def self.autorun = @installed = true
          def self.run(_arguments) = nil
          def run = nil
        end
      end
    end
  RUBY

  private

  # A bundle of path gems, so nothing is installed: ours, and one that needs what we replace.
  def in_bundle(script) = with_bundle { |run| run.call('-e', script) }

  # `lines` are more of the Gemfile. The first run writes the lockfile, later ones find it.
  def with_bundle(lines = '', more = {})
    files = { 'Gemfile' => "gem 'fast_rspec', path: '#{ROOT}'\ngem 'reporters', path: 'vendor'\n#{lines}",
              'vendor/reporters/reporters.gemspec' => gemspec('reporters', needs: %w[minitest simplecov]),
              'vendor/minitest/minitest.gemspec' => gemspec('minitest', version: '5.27.0'),
              'vendor/minitest/lib/minitest.rb' => RUNNING_MINITEST,
              'vendor/minitest/lib/minitest/autorun.rb' => "require 'minitest'",
              'vendor/simplecov/simplecov.gemspec' => gemspec('simplecov'),
              'vendor/simplecov/lib/simplecov.rb' => 'module SimpleCov; UPSTREAM = true; end', **more }
    with_upstream(files) do |dir|
      env = Bundler.unbundled_env.merge('BUNDLE_GEMFILE' => "#{dir}/Gemfile")
      yield lambda { |*command|
        Open3.capture2e(env, RbConfig.ruby, '-rbundler/setup', *command, unsetenv_others: true, chdir: dir).first
      }
    end
  end

  def gemspec(name, version: '1.0.0', needs: [])
    <<~RUBY
      Gem::Specification.new do |spec|
        spec.name = '#{name}'
        spec.version = '#{version}'
        spec.summary = spec.author = 'test'
        #{needs.map { |gem| "spec.add_dependency '#{gem}'" }.join("\n  ")}
      end
    RUBY
  end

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
