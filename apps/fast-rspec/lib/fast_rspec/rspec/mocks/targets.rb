# frozen_string_literal: true

module RSpec
  module Mocks
    # Turns `allow(x).to matcher` into a call of the matcher's `setup_...` method.
    module TargetDelegationClassMethods
      def delegate_to(matcher_method)
        define_method(:to) do |matcher, &block|
          raise_unsupported_matcher(:to, matcher) unless Matchers::Matcher === matcher

          matcher.__send__(matcher_method, target, &block)
        end
      end

      def delegate_not_to(matcher_method, options = {})
        method_name = options.fetch(:from)
        define_method(method_name) do |matcher, &block|
          case matcher
          when Matchers::Receive, Matchers::HaveReceived then matcher.__send__(matcher_method, target, &block)
          when Matchers::ReceiveMessages, Matchers::ReceiveMessageChain
            raise_negation_unsupported(method_name, matcher)
          else raise_unsupported_matcher(method_name, matcher)
          end
        end
      end

      def disallow_negation(method_name)
        define_method(method_name) { |matcher, *_args| raise_negation_unsupported(method_name, matcher) }
      end
    end

    module TargetDelegationInstanceMethods
      attr_reader :target

      private

      def raise_unsupported_matcher(method_name, matcher)
        raise UnsupportedMatcherError,
              'only the `receive`, `have_received` and `receive_messages` matchers are supported ' \
              "with `#{expression}(...).#{method_name}`, but you have provided: #{matcher}"
      end

      def raise_negation_unsupported(method_name, matcher)
        raise NegationUnsupportedError,
              "`#{expression}(...).#{method_name} #{matcher.matcher_name}` is not supported since it " \
              "doesn't really make sense. What would it even mean?"
      end
    end

    class TargetBase
      extend TargetDelegationClassMethods
      include TargetDelegationInstanceMethods

      def initialize(target)
        @target = target
      end
    end

    # Kept separate so that minitest's expectation objects can borrow them.
    module ExpectationTargetMethods
      extend TargetDelegationClassMethods
      include TargetDelegationInstanceMethods

      def expression = :expect

      delegate_to :setup_expectation
      delegate_not_to :setup_negative_expectation, from: :not_to
      delegate_not_to :setup_negative_expectation, from: :to_not
    end

    # What `expect` returns when rspec-expectations is not there to provide its own.
    class ExpectationTarget < TargetBase
      include ExpectationTargetMethods
    end

    class AllowanceTarget < TargetBase
      def expression = :allow

      delegate_to :setup_allowance
      disallow_negation :not_to
      disallow_negation :to_not
    end

    class AnyInstanceAllowanceTarget < TargetBase
      def expression = :allow_any_instance_of

      delegate_to :setup_any_instance_allowance
      disallow_negation :not_to
      disallow_negation :to_not
    end

    class AnyInstanceExpectationTarget < TargetBase
      def expression = :expect_any_instance_of

      delegate_to :setup_any_instance_expectation
      delegate_not_to :setup_any_instance_negative_expectation, from: :not_to
      delegate_not_to :setup_any_instance_negative_expectation, from: :to_not
    end
  end
end
