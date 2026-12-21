# frozen_string_literal: true

require 'coverage'

module SimpleCov
  module Configuration
    # What is measured: lines, branches and methods, as far as the running engine can.
    module Criteria
      # :method is newer than 0.22; upstream added it later under the same name.
      SUPPORTED_COVERAGE_CRITERIA = %i[line branch method].freeze
      DEFAULT_COVERAGE_CRITERION = :line

      def coverage_criterion(criterion = nil)
        return @coverage_criterion ||= primary_coverage unless criterion

        raise_if_criterion_unsupported(criterion)
        @coverage_criterion = criterion
      end

      def enable_coverage(criterion)
        raise_if_criterion_unsupported(criterion)
        warn_if_not_measurable(criterion)
        coverage_criteria << criterion
      end

      # The criterion a bare number stands for in minimum_coverage and friends.
      def primary_coverage(criterion = nil)
        return @primary_coverage ||= DEFAULT_COVERAGE_CRITERION if criterion.nil?

        raise_if_criterion_disabled(criterion)
        @primary_coverage = criterion
      end

      def coverage_criteria = @coverage_criteria ||= Set[primary_coverage]

      def coverage_criterion_enabled?(criterion) = coverage_criteria.member?(criterion)

      def clear_coverage_criteria
        @coverage_criteria = nil
      end

      def branch_coverage? = branch_coverage_supported? && coverage_criterion_enabled?(:branch)

      def method_coverage? = method_coverage_supported? && coverage_criterion_enabled?(:method)

      # Every Ruby we run on (3.2+) takes arguments; upstream asks because it also ran on 2.4.
      def coverage_start_arguments_supported? = true

      def branch_coverage_supported? = Coverage.supported?(:branches)

      def method_coverage_supported? = Coverage.supported?(:methods)

      def coverage_for_eval_supported? = Coverage.supported?(:eval)

      def coverage_for_eval_enabled? = @coverage_for_eval_enabled ||= false

      def enable_coverage_for_eval
        return @coverage_for_eval_enabled = true if coverage_for_eval_supported?

        warn 'Coverage for eval is not available; Use Ruby 3.2.0 or later'
      end

      private

      # TruffleRuby counts lines only: the suite still runs, and its line numbers are right.
      def warn_if_not_measurable(criterion)
        return if criterion == :line || public_send(:"#{criterion}_coverage_supported?")

        warn "SimpleCov: #{RUBY_ENGINE} does not measure #{criterion} coverage; it is left out of the report"
      end

      def raise_if_criterion_disabled(criterion)
        raise_if_criterion_unsupported(criterion)
        return if coverage_criterion_enabled?(criterion)

        raise "Coverage criterion #{criterion}, is disabled! " \
              "Please enable it first through enable_coverage #{criterion} (if supported)"
      end

      def raise_if_criterion_unsupported(criterion)
        return if SUPPORTED_COVERAGE_CRITERIA.include?(criterion)

        raise "Unsupported coverage criterion #{criterion}, supported values are #{SUPPORTED_COVERAGE_CRITERIA}"
      end
    end
  end
end
