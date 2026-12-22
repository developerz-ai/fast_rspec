# frozen_string_literal: true

require_relative 'version'

# One gem line replaces the whole test stack. See AGENTS.md and docs/idea/.
#
# This file is what every part of the gem builds on. It stays apart from `fast_rspec`, which is
# what Bundler.require loads: `bin/rails test` and `rspec` get here long before Rails exists, and
# `require 'fast_rspec'` still has to have its effect when the app's Gemfile is loaded.
module FastRspec
  class Error < StandardError; end

  autoload :Autoloads,     'fast_rspec/autoloads'
  autoload :CLI,           'fast_rspec/cli'
  autoload :Configuration, 'fast_rspec/configuration'
  autoload :Detect,        'fast_rspec/detect'
  autoload :Isolation,     'fast_rspec/isolation'
  autoload :Render,        'fast_rspec/render'
  autoload :Runner,        'fast_rspec/runner'
  autoload :Wiring,        'fast_rspec/wiring/registry'

  # Upstream require paths (`rspec`, `minitest`, `webmock`, …) that load our implementations.
  LIB = File.expand_path('..', __dir__).freeze
  COMPAT = File.join(LIB, 'compat').freeze

  class << self
    def configuration
      @configuration ||= Configuration.new
    end

    def configure
      yield configuration
    end

    # FAST_RSPEC_DEBUG=1 says what was detected and configured, and why.
    def debug
      warn "fast_rspec: #{yield}" if ENV['FAST_RSPEC_DEBUG'] == '1'
    end

    # Our Minitest is told from upstream's by a method only it has.
    def upstream_minitest? = defined?(::Minitest::Runnable) && !::Minitest.respond_to?(:legacy_api?)

    # Half of upstream's framework and half of ours would fail in ways nobody can make sense of.
    def refuse_upstream_runner!
      name = if defined?(::RSpec::Core::Runner) && !ours?(::RSpec::Core::Runner) then 'rspec-core'
             elsif upstream_minitest? && ::Minitest.class_variable_get(:@@installed_at_exit) then 'minitest'
             end
      return unless name

      raise Error, "upstream #{name} is already running this suite. Remove `gem '#{name}'` from the Gemfile; if a " \
                   "binstub such as bin/#{name[/\A\w+/]} starts it, run `bundle binstubs fast_rspec --force`."
    end

    # Puts our require paths ahead of any upstream gem another dependency pulled into the bundle.
    def shadow_upstream!
      return if $LOAD_PATH.first == COMPAT

      [LIB, COMPAT].each do |path|
        $LOAD_PATH.delete(path)
        $LOAD_PATH.unshift(path)
      end
    end

    private

    def ours?(klass) = klass.instance_method(:run).source_location.first.start_with?(LIB)
  end
end

FastRspec.shadow_upstream!
# Not an autoload: `require 'simplecov'` may have defined the module before we get here.
require_relative 'batteries'
FastRspec::Batteries.start_coverage if ENV.key?('FAST_RSPEC_COVERAGE')
