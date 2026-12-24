# frozen_string_literal: true

require 'fast_rspec/rspec/support'
require 'fast_rspec/rspec/support/matcher_definition'
require 'fast_rspec/rspec/support/object_formatter'

RSpec::Support.define_optimized_require_for_rspec(:matchers) { |path| require "rspec/#{path}" }

require 'fast_rspec/rspec/matchers/english_phrasing'
require 'fast_rspec/rspec/matchers/composable'
require 'fast_rspec/rspec/matchers/built_in'
require 'fast_rspec/rspec/matchers/generated_descriptions'
require 'fast_rspec/rspec/matchers/dsl'
require 'fast_rspec/rspec/matchers/matcher_delegator'
require 'fast_rspec/rspec/matchers/aliased_matcher'
require 'fast_rspec/rspec/matchers/multi_matcher_diff'

module RSpec
  # The matchers, as methods to mix into examples.
  module Matchers
    BE_PREDICATE_REGEX = /^(?:be_(?:an?_)?)(.*)/
    HAS_REGEX = /^(?:have_)(.*)/
    DYNAMIC_MATCHER_REGEX = Regexp.union(BE_PREDICATE_REGEX, HAS_REGEX)
    private_constant :DYNAMIC_MATCHER_REGEX

    extend DSL

    # Public here, unlike in example groups that extend the DSL.
    def self.alias_matcher(...) = super # rubocop:disable Lint/UselessMethodDefinition

    def self.configuration = Expectations.configuration

    def self.is_a_matcher?(obj)
      return true if BuiltIn::BaseMatcher === obj # a test may have stubbed `is_a?`

      # The odd method name tells doubles that answer everything from matchers.
      return false if obj.respond_to?(:i_respond_to_everything_so_im_not_really_a_matcher)

      obj.respond_to?(:matches?) &&
        (obj.respond_to?(:failure_message) || obj.respond_to?(:failure_message_for_should))
    rescue NoMethodError # a BasicObject
      false
    end

    def self.is_a_describable_matcher?(obj) = is_a_matcher?(obj) && obj.respond_to?(:description)

    Support.register_matcher_definition { |obj| is_a_matcher?(obj) }

    def aggregate_failures(label = nil, metadata = {}, &)
      Expectations::FailureAggregator.new(label, metadata).aggregate(&)
    end

    def be_truthy = BuiltIn::BeTruthy.new
    alias_matcher :a_truthy_value, :be_truthy

    def be_falsey = BuiltIn::BeFalsey.new
    alias_matcher :be_falsy, :be_falsey
    alias_matcher :a_falsey_value, :be_falsey
    alias_matcher :a_falsy_value, :be_falsey

    def be_nil = BuiltIn::BeNil.new
    alias_matcher :a_nil_value, :be_nil

    def be(*args) = args.empty? ? BuiltIn::Be.new : equal(*args)
    alias_matcher :a_value, :be, klass: AliasedMatcherWithOperatorSupport

    def be_a(klass) = be_a_kind_of(klass)
    alias be_an be_a

    def be_an_instance_of(expected) = BuiltIn::BeAnInstanceOf.new(expected)
    alias be_instance_of be_an_instance_of
    alias_matcher :an_instance_of, :be_an_instance_of

    def be_a_kind_of(expected) = BuiltIn::BeAKindOf.new(expected)
    alias be_kind_of be_a_kind_of
    alias_matcher :a_kind_of, :be_a_kind_of

    def be_between(min, max) = BuiltIn::BeBetween.new(min, max)
    alias_matcher :a_value_between, :be_between

    def be_within(delta) = BuiltIn::BeWithin.new(delta)
    alias_matcher :a_value_within, :be_within
    alias_matcher :within, :be_within

    def change(receiver = nil, message = nil, &) = BuiltIn::Change.new(receiver, message, &)
    alias_matcher :a_block_changing, :change
    alias_matcher :changing, :change

    def contain_exactly(*items) = BuiltIn::ContainExactly.new(items)
    alias_matcher :a_collection_containing_exactly, :contain_exactly
    alias_matcher :containing_exactly, :contain_exactly

    def cover(*values) = BuiltIn::Cover.new(*values)
    alias_matcher :a_range_covering, :cover
    alias_matcher :covering, :cover

    def end_with(*expected) = BuiltIn::EndWith.new(*expected)
    alias_matcher :a_collection_ending_with, :end_with
    alias_matcher :a_string_ending_with, :end_with
    alias_matcher :ending_with, :end_with

    def eq(expected) = BuiltIn::Eq.new(expected)
    alias_matcher :an_object_eq_to, :eq
    alias_matcher :eq_to, :eq

    def eql(expected) = BuiltIn::Eql.new(expected)
    alias_matcher :an_object_eql_to, :eql
    alias_matcher :eql_to, :eql

    def equal(expected) = BuiltIn::Equal.new(expected)
    alias_matcher :an_object_equal_to, :equal
    alias_matcher :equal_to, :equal

    def exist(*) = BuiltIn::Exist.new(*)
    alias_matcher :an_object_existing, :exist
    alias_matcher :existing, :exist

    def have_attributes(expected) = BuiltIn::HaveAttributes.new(expected)
    alias_matcher :an_object_having_attributes, :have_attributes
    alias_matcher :having_attributes, :have_attributes

    def include(*expected) = BuiltIn::Include.new(*expected)
    alias_matcher :a_collection_including, :include
    alias_matcher :a_string_including, :include
    alias_matcher :a_hash_including, :include
    alias_matcher :including, :include

    def all(expected) = BuiltIn::All.new(expected)

    def match(expected) = BuiltIn::Match.new(expected)
    alias_matcher :match_regex, :match
    alias_matcher :an_object_matching, :match
    alias_matcher :a_string_matching, :match
    alias_matcher :matching, :match

    def match_array(items) = contain_exactly(*items)
    alias_matcher(:an_array_matching, :match_array) do |description|
      description.sub('contain exactly', 'an array containing exactly')
    end

    def output(expected = nil) = BuiltIn::Output.new(expected)
    alias_matcher :a_block_outputting, :output

    def raise_error(error = BuiltIn::RaiseError::UndefinedValue, message = nil, &)
      BuiltIn::RaiseError.new(error, message, &)
    end
    alias raise_exception raise_error
    alias_matcher(:a_block_raising, :raise_error) { |description| description.sub('raise', 'a block raising') }
    alias_matcher(:raising, :raise_error) { |description| description.sub('raise', 'raising') }

    def respond_to(*names) = BuiltIn::RespondTo.new(*names)
    alias_matcher :an_object_responding_to, :respond_to
    alias_matcher :responding_to, :respond_to

    def satisfy(description = nil, &) = BuiltIn::Satisfy.new(description, &)
    alias_matcher :an_object_satisfying, :satisfy
    alias_matcher :satisfying, :satisfy

    def start_with(*expected) = BuiltIn::StartWith.new(*expected)
    alias_matcher :a_collection_starting_with, :start_with
    alias_matcher :a_string_starting_with, :start_with
    alias_matcher :starting_with, :start_with

    def throw_symbol(expected_symbol = nil, expected_arg = nil)
      BuiltIn::ThrowSymbol.new(expected_symbol, expected_arg)
    end
    alias_matcher(:a_block_throwing, :throw_symbol) { |description| description.sub('throw', 'a block throwing') }
    alias_matcher(:throwing, :throw_symbol) { |description| description.sub('throw', 'throwing') }

    def yield_control = BuiltIn::YieldControl.new
    alias_matcher :a_block_yielding_control, :yield_control
    alias_matcher :yielding_control, :yield_control

    def yield_with_no_args = BuiltIn::YieldWithNoArgs.new
    alias_matcher :a_block_yielding_with_no_args, :yield_with_no_args
    alias_matcher :yielding_with_no_args, :yield_with_no_args

    def yield_with_args(*) = BuiltIn::YieldWithArgs.new(*)
    alias_matcher :a_block_yielding_with_args, :yield_with_args
    alias_matcher :yielding_with_args, :yield_with_args

    def yield_successive_args(*) = BuiltIn::YieldSuccessiveArgs.new(*)
    alias_matcher :a_block_yielding_successive_args, :yield_successive_args
    alias_matcher :yielding_successive_args, :yield_successive_args

    private

    # `be_empty` and `have_key(:a)` ask the object `empty?` and `has_key?(:a)`.
    ruby2_keywords def method_missing(method, *, &)
      case method
      when BE_PREDICATE_REGEX then BuiltIn::BePredicate.new(method, *, &)
      when HAS_REGEX then BuiltIn::Has.new(method, *, &)
      else super
      end
    end

    def respond_to_missing?(method, *)
      DYNAMIC_MATCHER_REGEX.match?(method) || super
    end
  end
end
