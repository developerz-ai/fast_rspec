# frozen_string_literal: true

module RSpec
  module Matchers
    module BuiltIn
      # What `eq` and `eql` share: they differ in the comparison and in what they call it.
      class Equality < BaseMatcher
        def failure_message
          "\nexpected: #{expected_encoding}#{expected_formatted}\n     " \
            "got: #{actual_encoding}#{actual_formatted}\n\n(compared using #{comparison})\n"
        end

        def failure_message_when_negated
          "\nexpected: value != #{expected_formatted}\n     " \
            "got: #{actual_formatted}\n\n(compared using #{comparison})\n"
        end

        def diffable? = true

        private

        # Strings that look alike are told apart by their encodings.
        def encodings_differ?
          String === actual && String === expected && actual.encoding != expected.encoding
        end

        def expected_encoding = encoding_label(expected)
        def actual_encoding = encoding_label(actual)

        def encoding_label(string)
          "#<Encoding:#{string.encoding.name}> " if encodings_differ?
        end
      end
      private_constant :Equality
    end
  end
end
