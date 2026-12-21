# frozen_string_literal: true

require 'fast_rspec/rspec/matchers/built_in/base_matcher'

module RSpec
  module Matchers
    module BuiltIn
      { 'all' => %i[All],
        'be' => %i[Be BeComparedTo BeFalsey BeHelpers BeNil BeTruthy],
        'be_between' => %i[BeBetween],
        'be_instance_of' => %i[BeAnInstanceOf],
        'be_kind_of' => %i[BeAKindOf],
        'be_within' => %i[BeWithin],
        'change' => %i[Change],
        'compound' => %i[Compound],
        'contain_exactly' => %i[ContainExactly],
        'count_expectation' => %i[CountExpectation],
        'cover' => %i[Cover],
        'eq' => %i[Eq],
        'eql' => %i[Eql],
        'equal' => %i[Equal],
        'exist' => %i[Exist],
        'has' => %i[BePredicate DynamicPredicate Has],
        'have_attributes' => %i[HaveAttributes],
        'include' => %i[Include],
        'match' => %i[Match],
        'operators' => %i[NegativeOperatorMatcher OperatorMatcher PositiveOperatorMatcher],
        'output' => %i[Output],
        'raise_error' => %i[RaiseError],
        'respond_to' => %i[RespondTo],
        'satisfy' => %i[Satisfy],
        'start_or_end_with' => %i[EndWith StartOrEndWith StartWith],
        'throw_symbol' => %i[ThrowSymbol],
        'yield' => %i[YieldControl YieldProbe YieldSuccessiveArgs YieldWithArgs YieldWithNoArgs] }
        .each do |file, constants|
          constants.each { |name| autoload name, "fast_rspec/rspec/matchers/built_in/#{file}" }
        end
    end
  end
end
