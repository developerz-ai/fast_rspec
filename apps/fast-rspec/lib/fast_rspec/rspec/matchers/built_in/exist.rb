# frozen_string_literal: true

module RSpec
  module Matchers
    module BuiltIn
      # Asks `exist?`, `exists?` or both; when both answer they have to agree.
      class Exist < BaseMatcher
        # Their `exists?` is a deprecated alias that warns.
        WITH_DEPRECATED_ALIAS = [File, FileTest, Dir].freeze
        private_constant :WITH_DEPRECATED_ALIAS

        def initialize(*expected)
          super(expected)
        end

        def matches?(actual)
          ask(actual)
          conclusive? && @answers.first
        end

        def does_not_match?(actual)
          ask(actual)
          conclusive? && !@answers.first
        end

        def failure_message = "expected #{actual_formatted} to exist#{explanation}"
        def failure_message_when_negated = "expected #{actual_formatted} not to exist#{explanation}"

        private

        def ask(actual)
          @actual = actual
          predicates = %i[exist? exists?].select { |name| actual.respond_to?(name) }
          predicates.delete(:exists?) if WITH_DEPRECATED_ALIAS.any? { |mod| mod == actual } # rubocop:disable Performance/RedundantEqualityComparisonBlock -- `any?(pattern)` calls `===`
          @answers = predicates.map { |name| actual.__send__(name, *expected) }
        end

        def conclusive? = distinct_answers == 1

        def distinct_answers = @answers.map { |answer| !!answer }.uniq.size

        def explanation
          case distinct_answers
          when 0 then ' but it does not respond to either `exist?` or `exists?`'
          when 2
            " but `exist?` and `exists?` returned different values:\n\n " \
            "exist?: #{@answers.first}\nexists?: #{@answers.last}"
          end
        end
      end
    end
  end
end
