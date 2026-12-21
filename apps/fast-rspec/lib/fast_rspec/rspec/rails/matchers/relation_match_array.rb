# frozen_string_literal: true

# `expect(relation).to match_array(records)`, by way of the `=~` operator matcher.
if defined?(ActiveRecord::Relation) && defined?(RSpec::Matchers::BuiltIn::OperatorMatcher)
  RSpec::Matchers::BuiltIn::OperatorMatcher.register(ActiveRecord::Relation, '=~',
                                                     RSpec::Matchers::BuiltIn::ContainExactly)
end
