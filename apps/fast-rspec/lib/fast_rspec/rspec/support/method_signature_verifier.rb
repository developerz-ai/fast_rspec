# frozen_string_literal: true

require 'fast_rspec/rspec/support'
require 'fast_rspec/rspec/support/matcher_definition'
require 'fast_rspec/rspec/support/method_signature'

module RSpec
  module Support
    # Which arguments `respond_to(...).with(...)` asks a method to accept.
    class MethodSignatureExpectation
      attr_reader :min_count, :max_count, :keywords
      attr_accessor :expect_unlimited_arguments, :expect_arbitrary_keywords

      def initialize
        @min_count = @max_count = nil
        @keywords = []
        @expect_unlimited_arguments = @expect_arbitrary_keywords = false
      end

      def max_count=(number)
        @max_count = validated(number)
      end

      def min_count=(number)
        @min_count = validated(number)
      end

      def keywords=(values)
        @keywords = values.to_a
      end

      def empty?
        min_count.nil? && keywords.empty? && !expect_arbitrary_keywords && !expect_unlimited_arguments
      end

      private

      def validated(number)
        return number if number.nil? || (number.is_a?(Integer) && !number.negative?)

        raise ArgumentError, 'must be a non-negative integer or nil'
      end
    end

    # Checks a list of arguments, or a MethodSignatureExpectation, against a MethodSignature.
    class MethodSignatureVerifier
      attr_reader :non_kw_args, :kw_args, :min_non_kw_args, :max_non_kw_args

      def initialize(signature, args = [])
        @signature = signature
        @non_kw_args, @kw_args = split_args(args)
        @min_non_kw_args = @max_non_kw_args = @non_kw_args
        @arbitrary_kw_args = @unlimited_args = false
      end

      def with_expectation(expectation)
        return self unless MethodSignatureExpectation === expectation

        if expectation.empty?
          @min_non_kw_args = @max_non_kw_args = @non_kw_args = nil
          @kw_args = []
        else
          @min_non_kw_args = @non_kw_args = expectation.min_count || 0
          @max_non_kw_args = expectation.max_count || @min_non_kw_args
          @kw_args = expectation.keywords
          @unlimited_args = expectation.expect_unlimited_arguments
          @arbitrary_kw_args = expectation.expect_arbitrary_keywords
        end
        self
      end

      def valid?
        missing_kw_args.empty? && invalid_kw_args.empty? && valid_non_kw_args? &&
          (!@arbitrary_kw_args || @signature.arbitrary_kw_args?) &&
          (!@unlimited_args || @signature.unlimited_args?)
      end

      def error_message
        if missing_kw_args.any?
          "Missing required keyword arguments: #{missing_kw_args.join(', ')}"
        elsif invalid_kw_args.any?
          "Invalid keyword arguments provided: #{invalid_kw_args.join(', ')}"
        elsif !valid_non_kw_args?
          "Wrong number of arguments. Expected #{@signature.non_kw_args_arity_description}, got #{non_kw_args}."
        end
      end

      private

      def valid_non_kw_args? = @signature.valid_non_kw_args?(min_non_kw_args, max_non_kw_args)
      def missing_kw_args = @signature.missing_kw_args_from(kw_args)
      def invalid_kw_args = @signature.invalid_kw_args_from(kw_args)

      # Returns [positional count, keyword names].
      def split_args(args)
        @signature.has_kw_args_in?(args) ? [args.size - 1, args.last.keys] : [args.size, []]
      end
    end

    StrictSignatureVerifier = MethodSignatureVerifier

    # For the arguments of an expectation, where a matcher such as `hash_including` may stand
    # in for all the keywords.
    class LooseSignatureVerifier < MethodSignatureVerifier
      private

      def split_args(args)
        @keywords_unknown = Support.is_a_matcher?(args.last) && @signature.could_contain_kw_args?(args)
        @keywords_unknown ? super(args[0...-1]) : super
      end

      def missing_kw_args = @keywords_unknown ? [] : super
      def invalid_kw_args = @keywords_unknown ? [] : super
    end
  end
end
