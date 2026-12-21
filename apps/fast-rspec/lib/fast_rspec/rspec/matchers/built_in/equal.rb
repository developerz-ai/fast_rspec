# frozen_string_literal: true

module RSpec
  module Matchers
    module BuiltIn
      class Equal < BaseMatcher
        # Their identity is their value, so object ids would only be noise.
        LITERAL_SINGLETONS = [true, false, nil].freeze
        private_constant :LITERAL_SINGLETONS

        def failure_message
          return "\nexpected #{expected_formatted}\n     got #{actual_inspected}\n" if literal_singleton?(expected)

          <<~MESSAGE

            expected #{inspect_object(expected)}
                 got #{inspect_object(actual)}

            Compared using equal?, which compares object identity,
            but expected and actual are not the same object. Use
            `expect(actual).to eq(expected)` if you don't care about
            object identity in this example.

          MESSAGE
        end

        def failure_message_when_negated
          <<~MESSAGE

            expected not #{inspect_object(actual)}
                     got #{inspect_object(expected)}

            Compared using equal?, which compares object identity.

          MESSAGE
        end

        def diffable? = !literal_singleton?(expected)

        private

        def match(expected, actual) = actual.equal?(expected)

        def literal_singleton?(object) = LITERAL_SINGLETONS.include?(object)

        def actual_inspected = literal_singleton?(actual) ? actual_formatted : inspect_object(actual)

        def inspect_object(object)
          "#<#{object.class}:#{object.object_id}> => #{Support::ObjectFormatter.format(object)}"
        end
      end
    end
  end
end
