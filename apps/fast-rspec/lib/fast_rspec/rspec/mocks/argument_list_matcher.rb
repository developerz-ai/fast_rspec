# frozen_string_literal: true

require 'fast_rspec/rspec/support/fuzzy_matcher'
require 'fast_rspec/rspec/mocks/argument_matchers'

module RSpec
  module Mocks
    # Compares a call's arguments with those given to `with`.
    class ArgumentListMatcher
      ANY_ARGS = ArgumentMatchers::AnyArgsMatcher::INSTANCE
      NO_ARGS = ArgumentMatchers::NoArgsMatcher::INSTANCE
      private_constant :ANY_ARGS, :NO_ARGS

      attr_reader :expected_args

      ruby2_keywords def initialize(*expected_args)
        @expected_args = expected_args
        @matches_all = expected_args.size == 1 && ANY_ARGS.equal?(expected_args.first)
        ensure_expected_args_valid!
      end

      ruby2_keywords def args_match?(*actual_args)
        return true if @matches_all

        expected = resolve_expected_args_based_on(actual_args)
        expected.size == actual_args.size && !hash_given_for_keywords?(expected.last, actual_args.last) &&
          Support::FuzzyMatcher.values_match?(expected, actual_args)
      end

      # The expected list, with `any_args` widened to as many arguments as were given.
      def resolve_expected_args_based_on(actual_args)
        return [] if expected_args.size == 1 && NO_ARGS.equal?(expected_args.first)

        index = expected_args.index { |arg| ANY_ARGS.equal?(arg) }
        return expected_args unless index

        after = expected_args.size - index - 1
        any = [ArgumentMatchers::AnyArgMatcher::INSTANCE] * [actual_args.size - index - after, 0].max
        expected_args.first(index) + any + expected_args.last(after)
      end

      private

      # Ruby 3 would not take one for the other either. The reverse is allowed.
      def hash_given_for_keywords?(expected, actual)
        Hash === expected && Hash === actual &&
          Hash.ruby2_keywords_hash?(expected) && !Hash.ruby2_keywords_hash?(actual)
      end

      def ensure_expected_args_valid!
        if expected_args.count { |arg| ANY_ARGS.equal?(arg) } > 1
          raise ArgumentError, '`any_args` can only be passed to ' \
                               '`with` once but you have passed it multiple times.'
        elsif expected_args.size > 1 && expected_args.any? { |arg| NO_ARGS.equal?(arg) }
          raise ArgumentError, '`no_args` can only be passed as a ' \
                               'singleton argument to `with` (i.e. `with(no_args)`), ' \
                               'but you have passed additional arguments.'
        end
      end
    end

    ArgumentListMatcher::MATCH_ALL = ArgumentListMatcher.new(ArgumentMatchers::AnyArgsMatcher::INSTANCE)
  end
end
