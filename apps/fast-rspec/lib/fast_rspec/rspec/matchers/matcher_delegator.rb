# frozen_string_literal: true

module RSpec
  module Matchers
    # An object with next to no methods of its own, so that nearly everything is delegated.
    class BaseDelegator
      KEPT = %i[
        __id__ __send__ __method__ object_id == === class respond_to? method dup clone
        initialize_dup initialize_copy initialize_clone
      ].freeze
      private_constant :KEPT

      (instance_methods - KEPT).each { |name| undef_method(name) }
    end

    # Wraps a matcher and forwards whatever a subclass does not override.
    class MatcherDelegator < BaseDelegator
      include Composable

      attr_reader :base_matcher

      def initialize(base_matcher) # rubocop:disable Lint/MissingSuper -- BaseDelegator has none
        @base_matcher = base_matcher
      end

      def method_missing(...) = base_matcher.__send__(...)

      def respond_to_missing?(name, include_all = false)
        super || base_matcher.respond_to?(name, include_all)
      end

      def initialize_copy(other)
        @base_matcher = @base_matcher.clone
        super
      end
    end
  end
end
