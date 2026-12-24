# frozen_string_literal: true

# What `require 'rspec/rails'` loads: the Rails matchers, the settings, and the spec types by name (each
# loads with its first group). The app must be loaded first; what gets defined depends on the
# frameworks it uses.

require 'rspec/core'
require 'rails/version'
require 'active_support'
require 'active_support/concern'
require 'active_support/core_ext/string'

require_relative '../base'
require_relative 'rails/version'
require_relative 'rails/feature_check'
require_relative 'rails/adapters'
require_relative 'rails/matchers'
require_relative 'rails/fixture_support'
require_relative 'rails/file_fixture_support'
require_relative 'rails/group_defaults'
require_relative 'rails/fixture_file_upload_support'
require_relative 'rails/view_rendering'
require_relative 'rails/example'
require_relative 'rails/vendor/capybara'
require_relative 'rails/configuration'
require_relative 'rails/active_record'
require_relative 'rails/late_names'

require 'fast_rspec/isolation'
require 'fast_rspec/rails/warm_up'
require 'fast_rspec/wiring/registry'

RSpec::Rails::LateNames.install!
FastRspec::RailsWarmUp.install!
FastRspec::Isolation.install!
FastRspec::Wiring.install!(:rspec)
