# frozen_string_literal: true

require 'fast_rspec/rspec/support/fuzzy_matcher'
require 'fast_rspec/rspec/support/matcher_definition'

module RSpec
  module Mocks
    # Placeholders for `with(...)`. They compare with `===` and describe themselves in failures.
    module ArgumentMatchers
      def any_args = AnyArgsMatcher::INSTANCE
      def anything = AnyArgMatcher::INSTANCE
      def no_args = NoArgsMatcher::INSTANCE
      def boolean = BooleanMatcher::INSTANCE

      def duck_type(*) = DuckTypeMatcher.new(*)

      def hash_including(*) = HashIncludingMatcher.new(ArgumentMatchers.anythingize_lonely_keys(*))
      def hash_excluding(*) = HashExcludingMatcher.new(ArgumentMatchers.anythingize_lonely_keys(*))
      alias hash_not_including hash_excluding

      def array_including(*args) = ArrayIncludingMatcher.new(ArgumentMatchers.list_from(args))
      def array_excluding(*args) = ArrayExcludingMatcher.new(ArgumentMatchers.list_from(args))

      def instance_of(klass) = InstanceOf.new(klass)
      alias an_instance_of instance_of

      def kind_of(klass) = KindOf.new(klass)
      alias a_kind_of kind_of

      # `hash_including(:a, b: 1)`: a key without a value only has to be there.
      def self.anythingize_lonely_keys(*args)
        hash = Hash === args.last ? args.pop : {}
        args.each { |key| hash[key] = AnyArgMatcher::INSTANCE }
        hash
      end

      # `array_including([1, 2])` means the same as `array_including(1, 2)`.
      def self.list_from(args) = args.size == 1 && Array === args.first ? args.first : args

      class SingletonMatcher
        private_class_method :new

        def self.inherited(subclass)
          super
          subclass.const_set(:INSTANCE, subclass.__send__(:new))
        end
      end

      class AnyArgsMatcher < SingletonMatcher
        def description = '*(any args)'
      end

      class AnyArgMatcher < SingletonMatcher
        def ===(_other) = true

        def description = 'anything'
      end

      class NoArgsMatcher < SingletonMatcher
        def description = 'no args'
      end

      class BooleanMatcher < SingletonMatcher
        def ===(value) = [true, false].include?(value)

        def description = 'boolean'
      end

      # Base for matchers of part of a hash.
      class BaseHashMatcher
        def initialize(expected)
          @expected = expected
        end

        def description
          shown = @expected.map { |key, value| [describe(key), describe(value)] }.to_h # rubocop:disable Style/MapToHash -- a subclass may have a `to_h` of its own
          "#{self.class::NAME}(#{shown.inspect.sub(/^\{/, '').sub(/\}$/, '')})"
        end

        private

        def describe(object) = Support.rspec_description_for_object(object)

        def pair_in?(actual, key, value)
          actual.key?(key) && Support::FuzzyMatcher.values_match?(value, actual[key])
        end
      end

      class HashIncludingMatcher < BaseHashMatcher
        NAME = 'hash_including'

        def ===(actual)
          @expected.all? { |key, value| pair_in?(actual, key, value) }
        rescue NoMethodError
          false
        end
      end

      class HashExcludingMatcher < BaseHashMatcher
        NAME = 'hash_not_including'

        def ===(actual)
          @expected.none? { |key, value| pair_in?(actual, key, value) }
        rescue NoMethodError
          false
        end
      end

      # Base for matchers of some elements of an array. The variables have upstream's names: WebMock
      # reads them, to match a pattern with symbol keys against parsed JSON.
      class BaseArrayMatcher
        def description
          elements = (@expected || @unexpected).map { |element| Support.rspec_description_for_object(element) }
          "#{self.class::NAME}(#{elements.join(', ')})"
        end

        private

        def in?(actual, element)
          actual.include?(element) || actual.any? { |item| Support::FuzzyMatcher.values_match?(element, item) }
        end
      end

      class ArrayIncludingMatcher < BaseArrayMatcher
        NAME = 'array_including'

        def initialize(expected)
          super()
          @expected = expected
        end

        def ===(actual)
          actual = actual.uniq
          @expected.uniq.all? { |element| in?(actual, element) }
        rescue NoMethodError
          false
        end
      end

      class ArrayExcludingMatcher < BaseArrayMatcher
        NAME = 'array_excluding'

        def initialize(unexpected)
          super()
          @unexpected = unexpected.uniq
        end

        def ===(actual)
          actual = actual.uniq
          @unexpected.none? { |element| in?(actual, element) }
        rescue NoMethodError
          false
        end
      end

      class DuckTypeMatcher
        def initialize(*methods_to_respond_to)
          @methods_to_respond_to = methods_to_respond_to
        end

        def ===(value) = @methods_to_respond_to.all? { |message| value.respond_to?(message) }

        def description = "duck_type(#{@methods_to_respond_to.map(&:inspect).join(', ')})"
      end

      class InstanceOf
        def initialize(klass)
          @klass = klass
        end

        def ===(actual) = actual.instance_of?(@klass)

        def description = "an_instance_of(#{@klass.name})"
      end

      class KindOf
        def initialize(klass)
          @klass = klass
        end

        def ===(actual) = actual.kind_of?(@klass) # rubocop:disable Style/ClassCheck -- doubles answer `kind_of?`

        def description = "kind of #{@klass.name}"
      end

      # By namespace, so that extensions can add their own.
      Support.register_matcher_definition do |object|
        object.class.name&.start_with?('RSpec::Mocks::ArgumentMatchers::')
      rescue NoMethodError # a BasicObject
        false
      end
    end
  end
end
