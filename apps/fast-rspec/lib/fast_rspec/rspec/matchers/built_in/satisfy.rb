# frozen_string_literal: true

module RSpec
  module Matchers
    module BuiltIn
      class Satisfy < BaseMatcher
        def initialize(description = nil, &block)
          super()
          @description = description
          @block = block
        end

        # `expect(x).to satisfy do |v| ... end` gives the block to `to`.
        def matches?(actual, &block)
          @block = block if block
          @actual = actual
          @block.call(actual)
        end

        def description = @description ||= "satisfy #{block_representation}"
        def failure_message = "expected #{actual_formatted} to #{description}"
        def failure_message_when_negated = "expected #{actual_formatted} not to #{description}"

        private

        def block_representation
          snippet = Expectations::BlockSnippetExtractor.extract(@block, matcher_name)
          snippet ? "expression `#{snippet}`" : 'block'
        end
      end
    end
  end
end
