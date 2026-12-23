# frozen_string_literal: true

require 'fast_rspec/rspec/support/method_signature_verifier'

module RSpec
  module Matchers
    module BuiltIn
      # super_diff builds its own message from the instance variables, so their names matter.
      class RespondTo < BaseMatcher
        def initialize(*names)
          super()
          @names = names
          @expected_arity = nil
          @expected_keywords = []
          @unlimited_arguments = @arbitrary_keywords = false
          @ignoring_method_signature_failure = false
        end

        def with(count)
          @expected_arity = count
          self
        end

        def with_keywords(*keywords)
          @expected_keywords = keywords
          self
        end
        alias and_keywords with_keywords

        def with_any_keywords
          @arbitrary_keywords = true
          self
        end
        alias and_any_keywords with_any_keywords

        def with_unlimited_arguments
          @unlimited_arguments = true
          self
        end
        alias and_unlimited_arguments with_unlimited_arguments

        def argument = self
        alias arguments argument

        def matches?(actual)
          @actual = actual
          @failing_method_names = @names.reject { |name| responds?(name) }
          @failing_method_names.empty?
        end

        def does_not_match?(actual)
          @actual = actual
          @failing_method_names = @names.select { |name| responds?(name) }
          @failing_method_names.empty?
        end

        def failure_message = "expected #{actual_formatted} to #{failure}"
        def failure_message_when_negated = "expected #{actual_formatted} not to #{failure}"

        def description
          names = @names.one? ? "##{@names.first}" : description_of(@names)
          "respond to #{names}#{signature_description}"
        end

        # For `have_attributes`, which prefers to find out by calling.
        def ignoring_method_signature_failure!
          @ignoring_method_signature_failure = true
        end

        private

        def failure
          "respond to #{@failing_method_names.map { |name| description_of(name) }.join(', ')}#{signature_description}"
        end

        def responds?(name) = @actual.respond_to?(name) && signature_fits?(name)

        def signature_fits?(name)
          return true if signature_expectation.empty?

          Support::StrictSignatureVerifier.new(signature_of(name)).with_expectation(signature_expectation).valid?
        rescue NameError # answered by method_missing
          return true if @ignoring_method_signature_failure

          raise ArgumentError, "The #{matcher_name} matcher requires that the actual object define the " \
                               "method(s) in order to check arity, but the method `#{name}` is not defined. " \
                               'Remove the arity check or define the method to continue.'
        end

        def signature_expectation
          Support::MethodSignatureExpectation.new.tap do |expectation|
            range = Range === @expected_arity ? @expected_arity : nil
            expectation.min_count = range ? range.min : @expected_arity
            expectation.max_count = range&.max
            expectation.keywords = @expected_keywords
            expectation.expect_unlimited_arguments = @unlimited_arguments
            expectation.expect_arbitrary_keywords = @arbitrary_keywords
          end
        end

        # `new` takes whatever `initialize` does.
        def signature_of(name)
          method = Support.method_handle_for(@actual, name)
          method = @actual.instance_method(:initialize) if name == :new && Class === @actual && method.owner == ::Class
          Support::MethodSignature.new(method)
        end

        def signature_description
          parts = []
          parts << "#{@expected_arity} argument#{'s' unless @expected_arity == 1}" if @expected_arity
          parts << keywords_description if @expected_keywords.any?
          parts << 'unlimited arguments' if @unlimited_arguments
          parts << 'any keywords' if @arbitrary_keywords
          " with #{parts.join(' and ')}" if parts.any?
        end

        def keywords_description
          *others, last = @expected_keywords.map(&:inspect)
          list = case others.size
                 when 0 then last
                 when 1 then "#{others.first} and #{last}"
                 else "#{others.join(', ')}, and #{last}"
                 end
          "keyword#{'s' if others.any?} #{list}"
        end
      end
    end
  end
end
