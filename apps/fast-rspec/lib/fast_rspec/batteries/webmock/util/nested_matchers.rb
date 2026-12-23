# frozen_string_literal: true

module WebMock
  module Util
    # Partial hashes and lists, ours or rspec-mocks', where a value stands in a pattern. rspec-mocks'
    # are recognized by name, so it need not be loaded.
    module NestedMatchers
      RSPEC = /\AR?Spec::Mocks::ArgumentMatchers::(\w+)\z/
      PARTIAL = /\A(?:Hash|Array)(?:Including|Excluding)Matcher\z/
      CLASS = Kernel.instance_method(:class)
      private_constant :CLASS

      # `hash_including("a" => 1)`, as it was written, in place of an object with its address. In a
      # description, one within another is a text in quotes.
      module Readable
        def inspect
          @expected.values.grep(Readable).inject(description) do |text, nested|
            text.sub(nested.description.inspect) { nested.inspect }
          end
        end
      end
      private_constant :Readable

      module_function

      # A BasicObject can be a matcher too, and answers nothing but ===.
      def class_of(value) = CLASS.bind_call(value)

      def rspec_type(value) = class_of(value).name&.slice(RSPEC, 1)

      def partial?(value)
        Matchers::HashArgumentMatcher === value || PARTIAL.match?(rspec_type(value))
      end

      # The matcher with what it expects put through the block, or itself when that changes nothing.
      def map(matcher)
        name = matcher.instance_variable_defined?(:@expected) ? :@expected : :@unexpected
        expected = matcher.instance_variable_get(name)
        mapped = yield expected
        return matcher if mapped.eql?(expected)

        matcher.dup.tap { |copy| copy.instance_variable_set(name, mapped) }
      end

      # Lists keep rspec-mocks' own inspect, as in WebMock 6.0.0.
      def readable(matcher)
        rspec_type(matcher)&.start_with?('Hash') ? matcher.dup.extend(Readable) : matcher
      end

      def any?(value)
        case value
        when Hash then value.each_value.any? { |nested| any?(nested) }
        when Array then value.any? { |nested| any?(nested) }
        else partial?(value)
        end
      end
    end
  end
end
