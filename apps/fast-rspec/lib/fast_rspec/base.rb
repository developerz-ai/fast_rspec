# frozen_string_literal: true

require_relative 'version'
require_relative 'upstream'

# One gem line replaces the whole test stack. See AGENTS.md and docs/idea/.
#
# This file is what every part of the gem builds on. It stays apart from `fast_rspec`, which is
# what Bundler.require loads: `bin/rails test` and `rspec` get here long before Rails exists, and
# `require 'fast_rspec'` still has to have its effect when the app's Gemfile is loaded.
module FastRspec
  autoload :Autoloads,     'fast_rspec/autoloads'
  autoload :CLI,           'fast_rspec/cli'
  autoload :Clock,         'fast_rspec/clock'
  autoload :Configuration, 'fast_rspec/configuration'
  autoload :Detect,        'fast_rspec/detect'
  autoload :Doctor,        'fast_rspec/doctor'
  autoload :Isolation,     'fast_rspec/isolation'
  autoload :Runner,        'fast_rspec/runner'
  autoload :Switches,      'fast_rspec/switches'
  autoload :Wiring,        'fast_rspec/wiring/registry'
  autoload :WorkerGroup,   'fast_rspec/worker_group'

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

    # Puts our require paths ahead of any upstream gem another dependency pulled into the bundle.
    def shadow_upstream!
      return if $LOAD_PATH.first == COMPAT

      [LIB, COMPAT].each do |path|
        $LOAD_PATH.delete(path)
        $LOAD_PATH.unshift(path)
      end
      Upstream.leave_what_is_loaded
    end
  end
end

FastRspec.shadow_upstream!
# Not an autoload: `require 'simplecov'` may have defined the module before we get here.
require_relative 'batteries'
FastRspec::Batteries.start_coverage if ENV.key?('FAST_RSPEC_COVERAGE')
