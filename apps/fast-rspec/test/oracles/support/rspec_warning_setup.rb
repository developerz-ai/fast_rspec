# frozen_string_literal: true

# The pinned helper infers this category from RUBY_VERSION, but TruffleRuby
# reports a compatible version without implementing the category.
return unless Warning.respond_to?(:categories) && !Warning.categories.include?(:strict_unused_block)

require 'rspec/support'
require 'rspec/support/spec/warnings'

warnings = RSpec::Support::Spec::Warnings
return unless defined?(warnings::SUPPORTED_WARNINGS)

flags = warnings::SUPPORTED_WARNINGS
return unless flags.include?(:strict_unused_block)

warnings.__send__(:remove_const, :SUPPORTED_WARNINGS)
warnings.const_set(:SUPPORTED_WARNINGS, (flags - [:strict_unused_block]).freeze)
