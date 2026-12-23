# frozen_string_literal: true

SimpleCov.profiles.define(:strict) do
  enable_coverage(*%i[branch method].select { |criterion| public_send(:"#{criterion}_coverage_supported?") })
  enable_coverage :eval if coverage_for_eval_supported?
  minimum_coverage(coverage_criteria.to_h { |criterion| [criterion, 100] })
end
