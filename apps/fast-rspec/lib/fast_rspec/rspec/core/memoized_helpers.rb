# frozen_string_literal: true

require 'fast_rspec/rspec/support/reentrant_mutex'

module RSpec
  module Core
    # `let`, `subject` and the one-liner syntax (`is_expected`, `should`).
    module MemoizedHelpers
      CREATION_LOCK = Mutex.new
      # Specs about RSpec replace the constant while they run.
      RSPEC = ::RSpec
      private_constant :CREATION_LOCK, :RSPEC

      # The implicit subject: an instance of the described class, or whatever was described.
      def subject
        __memoized.fetch_or_store(:subject) do
          described = described_class || self.class.metadata.fetch(:description_args).first
          described.is_a?(Class) ? described.new : described
        end
      end

      def should(matcher = nil, message = nil)
        enforce_value_expectation(matcher, 'should')
        RSpec::Expectations::PositiveExpectationHandler.handle_matcher(subject, matcher, message)
      end

      def should_not(matcher = nil, message = nil)
        enforce_value_expectation(matcher, 'should_not')
        RSpec::Expectations::NegativeExpectationHandler.handle_matcher(subject, matcher, message)
      end

      def is_expected
        expect(subject)
      end

      class << self
        # The module holding a group's `let` bodies. The methods defined on the group itself wrap
        # them with memoization, so `super` in a body reaches the parent group's definition.
        def module_for(example_group)
          return example_group.const_get(:LetDefinitions, false) if example_group.const_defined?(:LetDefinitions, false)

          named_subjects = Module.new
          example_group.const_set(:NamedSubjectPreventSuper, named_subjects)
          example_group.const_set(:LetDefinitions, Module.new { include named_subjects })
        end

        def define_helpers_on(example_group)
          example_group.include(module_for(example_group))
        end
      end

      private

      # Most examples use no memoized helper, so the store is created on first use. Threads
      # started by an example may race for that.
      def __memoized
        @__memoized || CREATION_LOCK.synchronize do
          @__memoized ||= RSPEC.configuration.threadsafe? ? ThreadsafeMemoized.new : NonThreadSafeMemoized.new
        end
      end

      def __init_memoized
        @__memoized = nil
      end

      def enforce_value_expectation(matcher, method_name)
        return if matcher_supports_value_expectations?(matcher)

        formatted = RSpec::Support::ObjectFormatter.format(matcher)
        RSpec.deprecate(
          "#{method_name} #{formatted}",
          message: 'The implicit block expectation syntax is deprecated, you should pass a block to `expect` to use ' \
                   "the provided block expectation matcher (#{formatted}), or the matcher must implement " \
                   '`supports_value_expectations?`.'
        )
      end

      def matcher_supports_value_expectations?(matcher)
        matcher.supports_value_expectations?
      rescue StandardError
        true
      end
    end
  end
end

require_relative 'memoized_helpers/stores'
require_relative 'memoized_helpers/class_methods'
