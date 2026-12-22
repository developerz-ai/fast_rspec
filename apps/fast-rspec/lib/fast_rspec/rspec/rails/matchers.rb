# frozen_string_literal: true

require 'rspec/core/warnings'
require 'rspec/expectations'
require_relative 'feature_check'

module RSpec
  module Rails
    # Included in every example group. Matchers that need a controller or a response around them
    # are in modules of their own, which the spec types that have one include.
    module Matchers
    end
  end
end

require_relative 'matchers/base_matcher'
require_relative 'matchers/counting'
require_relative 'matchers/have_rendered'
require_relative 'matchers/redirect_to'
require_relative 'matchers/routing_matchers'
require_relative 'matchers/be_new_record'
require_relative 'matchers/be_a_new'
require_relative 'matchers/relation_match_array'
require_relative 'matchers/be_valid'
require_relative 'matchers/have_http_status'
require_relative 'matchers/send_email'

if RSpec::Rails::FeatureCheck.has_active_job?
  require_relative 'matchers/active_job'
  require_relative 'matchers/have_enqueued_mail'
end
require_relative 'matchers/action_cable' if RSpec::Rails::FeatureCheck.has_action_cable_testing?
require_relative 'matchers/action_mailbox' if RSpec::Rails::FeatureCheck.has_action_mailbox?
