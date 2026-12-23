# frozen_string_literal: true

module WebMock
  # Our equivalent of a partial hash, ours already or rspec-mocks'. In specs rspec-mocks' own
  # `hash_including` wins, and both mean the same here.
  module PartialHash
    KINDS = { 'HashIncludingMatcher' => Matchers::HashIncludingMatcher,
              'HashExcludingMatcher' => Matchers::HashExcludingMatcher }.freeze

    module_function

    # Nil for anything else.
    def from(matcher)
      return matcher if Matchers::HashArgumentMatcher === matcher

      KINDS[Util::NestedMatchers.rspec_type(matcher)]&.from_rspec_matcher(matcher)
    end
  end
end
