# frozen_string_literal: true

class Module
  # Defines expectation +new_name+ in terms of +assertion+. The value under test is passed as
  # the second argument (`must_equal`), as the first when +placement+ is true-ish
  # (`must_include`), or as the block for :block (`must_raise`).
  def infect_an_assertion(assertion, new_name, placement = false) # rubocop:disable Style/OptionalBooleanParameter
    legacy = Minitest.legacy_api?
    Minitest::Spec.define_expectation(legacy ? Minitest::Expectation : self, assertion, new_name, placement)
    Minitest::Spec.define_global_expectation(self, new_name, placement == :block) if legacy
  end
end
