# frozen_string_literal: true

module RSpec
  module Matchers
    # One or more expected/actual pairs to diff under a failure message.
    class MultiMatcherDiff
      DEFAULT_DIFF_LABEL = 'Diff:'
      DESCRIPTION_MAX_LENGTH = 65
      EMPTY_COLORED_DIFF = "\e[0m\n\e[0m"
      private_constant :EMPTY_COLORED_DIFF

      class << self
        def from(expected, actual)
          self === expected ? expected : new([[expected, DEFAULT_DIFF_LABEL, actual]]) # rubocop:disable Style/CaseEquality
        end

        def for_many_matchers(matchers)
          new(matchers.map { |matcher| [matcher.expected, diff_label_for(matcher), matcher.actual] })
        end

        private

        # super_diff's version of `for_many_matchers` calls it.
        def diff_label_for(matcher)
          description = Support::ObjectFormatter.format(matcher)
          if description.length > DESCRIPTION_MAX_LENGTH
            description = "#{description[0...(DESCRIPTION_MAX_LENGTH - 3)]}..."
          end
          "Diff for (#{description}):"
        end
      end

      # expected_list: [expected, label, actual] triples.
      def initialize(expected_list)
        @expected_list = expected_list
      end

      def message_with_diff(message, differ)
        diffs = @expected_list.filter_map do |expected, label, actual|
          labelled(label, differ.diff(actual, expected))
        end
        diffs.empty? ? message : "#{message}\n#{diffs.join("\n")}"
      end

      private

      def labelled(label, diff)
        return if diff.strip.empty?
        return "#{label}#{diff}" unless diff == EMPTY_COLORED_DIFF

        "#{label}\n  <The diff is empty, are your objects producing identical `#inspect` output?>"
      end
    end
  end
end
