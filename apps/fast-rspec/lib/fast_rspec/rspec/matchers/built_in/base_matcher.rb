# frozen_string_literal: true

module RSpec
  module Matchers
    module BuiltIn
      # The matcher protocol with sensible answers. A subclass defines `match(expected, actual)`
      # or `matches?(actual)`, and overrides the messages that need it.
      class BaseMatcher
        include Composable

        # Also mixed into matchers made with the DSL.
        module DefaultFailureMessages
          def self.has_default_failure_messages?(matcher)
            matcher.method(:failure_message).owner == self &&
              matcher.method(:failure_message_when_negated).owner == self
          rescue NameError
            false
          end

          def failure_message = "expected #{description_of(@actual)} to #{description}"
          def failure_message_when_negated = "expected #{description_of(@actual)} not to #{description}"
        end

        # Spells hashes the same on every Ruby: `:a => 1`, not `:a=>1`.
        module HashFormatting
          module_function

          def improve_hash_formatting(inspect_string) = inspect_string.gsub(/(\S)=>(\S)/, '\1 => \2')
        end

        # For matchers that take the block given to `expect`, never a value.
        module BlockExpectation
          def supports_block_expectations? = true
          def supports_value_expectations? = false
        end

        include HashFormatting
        include DefaultFailureMessages

        UNDEFINED = Object.new.freeze

        attr_reader :actual, :expected, :rescued_exception
        attr_writer :matcher_name

        # The name in descriptions: `BeWithin` is "be_within".
        def self.matcher_name
          @matcher_name ||= name.split('::').last
                                .gsub(/([A-Z]+)([A-Z][a-z])/, '\1_\2')
                                .gsub(/([a-z\d])([A-Z])/, '\1_\2')
                                .downcase
        end

        def initialize(expected = UNDEFINED)
          @expected = expected unless UNDEFINED.equal?(expected)
        end

        def matches?(actual)
          @actual = actual
          match(expected, actual)
        end

        def match_unless_raises(*exceptions)
          exceptions = [Exception] if exceptions.empty?
          yield
          true
        rescue *exceptions => e
          @rescued_exception = e
          false
        end

        def description
          words = EnglishPhrasing.split_words(self.class.matcher_name)
          defined?(@expected) ? "#{words}#{EnglishPhrasing.list(@expected)}" : words
        end

        def matcher_name = @matcher_name || self.class.matcher_name

        def diffable? = false
        def supports_block_expectations? = false
        def supports_value_expectations? = true
        def expects_call_stack_jump? = false

        def expected_formatted = Support::ObjectFormatter.format(@expected)
        def actual_formatted = Support::ObjectFormatter.format(@actual)
      end
    end
  end
end
