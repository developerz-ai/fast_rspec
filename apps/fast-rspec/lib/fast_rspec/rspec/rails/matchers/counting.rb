# frozen_string_literal: true

module RSpec
  module Rails
    module Matchers
      # `.exactly(2).times`, `.at_least(:once)`, `.twice` for matchers that count what they find.
      module Counting
        NAMED_COUNTS = { once: 1, twice: 2, thrice: 3 }.freeze

        def exactly(count) = expect_count(:exactly, count)

        def at_least(count) = expect_count(:at_least, count)

        def at_most(count) = expect_count(:at_most, count)

        def times = self

        NAMED_COUNTS.each_key { |name| define_method(name) { exactly(name) } }

        # `not_to` means none at all, whatever count the message mentions.
        def does_not_match?(actual)
          at_least(1)
          !matches?(actual)
        end

        def message_expectation_modifier = @count_relation.to_s.tr('_', ' ')

        private

        def expect_count(relation, count)
          @count_relation = relation
          @expected_number = NAMED_COUNTS.fetch(count) { Integer(count) }
          self
        end

        def expected_count?(number)
          case @count_relation
          when :exactly then number == @expected_number
          when :at_least then number >= @expected_number
          when :at_most then number <= @expected_number
          end
        end
      end
    end
  end
end
