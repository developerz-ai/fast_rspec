# frozen_string_literal: true

module RSpec
  module Rails
    module Matchers
      # The matcher protocol with its defaults. Subclasses, those of other gems included, define
      # `match(expected, actual)`, or `matches?` and their messages.
      class BaseMatcher
        include RSpec::Matchers::Composable

        # @api private
        UNDEFINED = Object.new.freeze

        attr_reader :actual, :expected, :rescued_exception
        attr_writer :matcher_name

        def initialize(expected = UNDEFINED)
          @expected = expected unless UNDEFINED.equal?(expected)
        end

        # 'have_http_status' for HaveHttpStatus.
        def self.matcher_name
          @matcher_name ||= name.split('::').last.gsub(/(?<=[A-Z])(?=[A-Z][a-z])|(?<=[a-z\d])(?=[A-Z])/, '_').downcase
        end

        def matcher_name = @matcher_name || self.class.matcher_name

        def matches?(actual)
          @actual = actual
          match(expected, actual)
        end

        # For matchers built on Rails' assertions; the failed one keeps its message.
        def match_unless_raises(*exceptions)
          exceptions = [Exception] if exceptions.empty?
          yield
          true
        rescue *exceptions => e
          @rescued_exception = e
          false
        end

        def description
          words = RSpec::Matchers::EnglishPhrasing.split_words(matcher_name)
          defined?(@expected) ? words + RSpec::Matchers::EnglishPhrasing.list(@expected) : words
        end

        def failure_message = "expected #{description_of(@actual)} to #{description}"

        def failure_message_when_negated = "expected #{description_of(@actual)} not to #{description}"

        def expected_formatted = RSpec::Support::ObjectFormatter.format(@expected)

        def actual_formatted = RSpec::Support::ObjectFormatter.format(@actual)

        def diffable? = false

        def supports_block_expectations? = false

        def expects_call_stack_jump? = false
      end
    end
  end
end
