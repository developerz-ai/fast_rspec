# frozen_string_literal: true

module RSpec
  module Matchers
    module BuiltIn
      class All < BaseMatcher
        # failed_objects maps the index of each item that did not match to its message.
        attr_reader :matcher, :failed_objects

        def initialize(matcher)
          super()
          @matcher = matcher
          @failed_objects = {}
        end

        def does_not_match?(_actual)
          raise NotImplementedError, '`expect().not_to all( matcher )` is not supported.'
        end

        def failure_message
          message = improve_hash_formatting(super)
          return "#{message}, but was not iterable" unless iterable?

          [message, *failed_objects.map { |index, text| message_for_item(index, text) }].join("\n\n")
        end

        def description = improve_hash_formatting("all #{description_of(matcher)}")

        private

        def match(_expected, actual)
          return false unless iterable?

          actual.each_with_index do |item, index|
            item_matcher = matcher.clone
            failed_objects[index] = item_matcher.failure_message unless item_matcher.matches?(item)
          end
          failed_objects.empty?
        end

        def message_for_item(index, text)
          text = "\n#{text}" unless text.start_with?("\n")
          indent("object at index #{index} failed to match:#{indent(text)}")
        end

        def indent(text)
          text.sub(/\n+\z/, '').gsub(/^(?=.*\S)/, '   ')
        end

        def iterable? = @actual.respond_to?(:each_with_index)

        def initialize_copy(other)
          @matcher = @matcher.clone
          @failed_objects = @failed_objects.clone
          super
        end
      end
    end
  end
end
