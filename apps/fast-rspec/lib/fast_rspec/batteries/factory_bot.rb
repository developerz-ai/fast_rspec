# frozen_string_literal: true

# These are there for any suite that loads upstream's.
autoload :Delegator,       'delegate'
autoload :SecureRandom,    'securerandom'
autoload :SimpleDelegator, 'delegate'
autoload :Singleton,       'singleton'
autoload :Timeout,         'timeout'

require 'fast_rspec/upstream'

# Our implementation of factory_bot 6.7 under upstream's constant. ActiveSupport is never
# required: its notifications, inflections and deprecations are used when the app loaded it.
module FactoryBot
  autoload :Deprecation, 'fast_rspec/batteries/factory_bot/deprecation'
  autoload :Enum, 'fast_rspec/batteries/factory_bot/enum'
  autoload :Linter, 'fast_rspec/batteries/factory_bot/linter'

  class << self
    attr_accessor :use_parent_strategy, :automatically_define_enum_traits, :sequence_setting_timeout,
                  :aliases, :definition_file_paths
  end

  self.use_parent_strategy = true
  self.automatically_define_enum_traits = true
  self.sequence_setting_timeout = 3
  self.aliases = [[/(.+)_id/, '\1'], [/(.*)/, '\1_id']]
  self.definition_file_paths = %w[factories test/factories spec/factories]
end

require_relative 'factory_bot/version'
require_relative 'factory_bot/errors'
require_relative 'factory_bot/arguments'
require_relative 'factory_bot/naming'
require_relative 'factory_bot/instrumentation'
require_relative 'factory_bot/uri_manager'
require_relative 'factory_bot/registry'
require_relative 'factory_bot/null_object'
require_relative 'factory_bot/decorator'
require_relative 'factory_bot/sequence'
require_relative 'factory_bot/attribute'
require_relative 'factory_bot/attribute_list'
require_relative 'factory_bot/declaration'
require_relative 'factory_bot/declaration_list'
require_relative 'factory_bot/callback'
require_relative 'factory_bot/definition'
require_relative 'factory_bot/definition_proxy'
require_relative 'factory_bot/trait'
require_relative 'factory_bot/strategy'
require_relative 'factory_bot/inline_sequences'
require_relative 'factory_bot/configuration'
require_relative 'factory_bot/internal'
require_relative 'factory_bot/syntax'
require_relative 'factory_bot/syntax_runner'
require_relative 'factory_bot/evaluator'
require_relative 'factory_bot/evaluator_class_definer'
require_relative 'factory_bot/assignment'
require_relative 'factory_bot/compiled_factory'
require_relative 'factory_bot/evaluation'
require_relative 'factory_bot/null_factory'
require_relative 'factory_bot/factory'
require_relative 'factory_bot/factory_runner'
require_relative 'factory_bot/api'

FactoryBot::Internal.register_default_strategies
