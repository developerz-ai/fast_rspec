# frozen_string_literal: true

require 'coverage'

module SimpleCov
  module Configuration
    # What is measured: lines, branches and methods, as far as the running engine can.
    module Criteria
      SUPPORTED_COVERAGE_CRITERIA = %i[line branch method oneshot_line].freeze
      DEFAULT_COVERAGE_CRITERION = :line
      ONESHOT_LINE_COVERAGE_CRITERION = :oneshot_line
      # Ruby measures one or the other.
      EXCLUSIVE = { line: :oneshot_line, oneshot_line: :line }.freeze
      private_constant :EXCLUSIVE

      IGNORABLE_BRANCH_TYPES = %i[implicit_else eval_generated].freeze
      IGNORABLE_METHOD_TYPES = %i[eval_generated].freeze
      THRESHOLD_OPTIONS = %i[minimum maximum exact maximum_drop ignore minimum_per_file maximum_missed
                             maximum_missed_per_file].freeze
      private_constant :THRESHOLD_OPTIONS

      # Switches a criterion on and sets everything about it in one place:
      #   coverage(:branch) { minimum 80; minimum 60, per: :file }
      #   coverage :branch, minimum: 80, primary: true
      def coverage(criterion, primary: false, enabled: true, oneshot: false, **thresholds, &block)
        criterion = oneshot_variant(criterion) if oneshot
        enabled ? enable_coverage(criterion) : disable_coverage(criterion)
        primary_coverage(criterion) if primary

        settings = CoverageCriterion.new(self, criterion)
        thresholds.each { |name, value| settings.public_send(known_option(name), value) }
        settings.instance_eval(&block) if block
        criterion
      end

      def enable_coverage(*criteria)
        criteria.each { |criterion| criterion == :eval ? enable_eval : enable_criterion(criterion) }
      end

      def disable_coverage(criterion)
        return @coverage_for_eval_enabled = false if criterion == :eval

        raise_if_criterion_unsupported(criterion)
        coverage_criteria.delete(criterion)
        @primary_coverage = nil if @primary_coverage == criterion
      end

      # The criterion a bare number stands for in minimum_coverage and friends.
      def primary_coverage(criterion = nil)
        self.primary_coverage = criterion if criterion
        @primary_coverage ||= if coverage_criterion_enabled?(DEFAULT_COVERAGE_CRITERION)
                                DEFAULT_COVERAGE_CRITERION
                              else
                                coverage_criteria.first
                              end
      end

      def primary_coverage=(criterion)
        raise_if_criterion_disabled(criterion)
        @primary_coverage = criterion
      end

      # 0.22's name for a value nothing read.
      def coverage_criterion(criterion = nil)
        raise_if_criterion_unsupported(criterion) if criterion
        @coverage_criterion = criterion if criterion
        @coverage_criterion || primary_coverage
      end

      def coverage_criteria = @coverage_criteria ||= Set[DEFAULT_COVERAGE_CRITERION]

      def coverage_criterion_enabled?(criterion) = coverage_criteria.member?(criterion)

      def clear_coverage_criteria
        @primary_coverage = nil
        @coverage_criteria = nil
      end

      def validate_coverage_criteria!
        return if coverage_criteria.any?

        raise ConfigurationError, 'At least one coverage criterion must be enabled. ' \
                                  'Re-enable one with `enable_coverage :line`, `:branch`, or `:method`.'
      end

      def line_coverage? = coverage_criterion_enabled?(:line) || coverage_criterion_enabled?(:oneshot_line)

      def branch_coverage? = branch_coverage_supported? && coverage_criterion_enabled?(:branch)

      def method_coverage? = method_coverage_supported? && coverage_criterion_enabled?(:method)

      # Every Ruby we run on (3.2+) takes arguments; upstream asks because it also ran on 2.4.
      def coverage_start_arguments_supported? = true

      # Takes Ruby's own names: :lines, :branches, :methods, :eval.
      def coverage_criterion_supported?(mode) = Coverage.supported?(mode)

      def branch_coverage_supported? = coverage_criterion_supported?(:branches)

      def method_coverage_supported? = coverage_criterion_supported?(:methods)

      def coverage_for_eval_supported? = coverage_criterion_supported?(:eval)

      def coverage_for_eval_enabled? = @coverage_for_eval_enabled ||= false

      def enable_coverage_for_eval
        Deprecation.replaced('enable_coverage_for_eval', '`SimpleCov.enable_coverage :eval`')
        enable_eval
      end

      # Branches and methods that are in Coverage's result but not in the source as written.
      def ignored_branches = @ignored_branches ||= []

      def ignored_methods = @ignored_methods ||= []

      def ignored_branch?(type) = ignored_branches.include?(type)

      def ignored_method?(type) = ignored_methods.include?(type)

      def ignore_branches(*types)
        Deprecation.replaced('ignore_branches', "`coverage(:branch) { ignore #{types.map(&:inspect).join(', ')} }`")
        ignore_generated(:branch, types)
      end

      def ignore_methods(*types)
        Deprecation.replaced('ignore_methods', "`coverage(:method) { ignore #{types.map(&:inspect).join(', ')} }`")
        ignore_generated(:method, types)
      end

      # Behind CoverageCriterion#ignore.
      def ignore_generated(criterion, types)
        list, known, setting = if criterion == :branch
                                 [ignored_branches, IGNORABLE_BRANCH_TYPES, 'ignore_branches']
                               else
                                 [ignored_methods, IGNORABLE_METHOD_TYPES, 'ignore_methods']
                               end
        unknown = types.find { |type| !known.include?(type) }
        return list.replace(list | types) unless unknown

        raise ConfigurationError, "Unsupported #{criterion} type #{unknown.inspect} for `#{setting}`. " \
                                  "Supported values are #{known.inspect}"
      end

      private

      def oneshot_variant(criterion)
        return ONESHOT_LINE_COVERAGE_CRITERION if criterion == :line

        raise ConfigurationError, '`oneshot: true` is only valid for `coverage :line`'
      end

      def known_option(name)
        return name if THRESHOLD_OPTIONS.include?(name)

        raise ConfigurationError, "Unknown `coverage` option #{name.inspect}. " \
                                  "Supported options are #{THRESHOLD_OPTIONS.inspect}."
      end

      def enable_criterion(criterion)
        raise_if_criterion_unsupported(criterion)
        warn_if_not_measurable(criterion)
        disable_coverage(EXCLUSIVE[criterion]) if EXCLUSIVE.key?(criterion)
        coverage_criteria << criterion
      end

      def enable_eval
        return @coverage_for_eval_enabled = true if coverage_for_eval_supported?

        warn 'Coverage for eval is not available on this Ruby'
      end

      # TruffleRuby counts lines only: the suite still runs, and its line numbers are right.
      def warn_if_not_measurable(criterion)
        return unless %i[branch method].include?(criterion)
        return if public_send(:"#{criterion}_coverage_supported?")

        warn "SimpleCov: #{RUBY_ENGINE} does not measure #{criterion} coverage; it is left out of the report"
      end

      def raise_if_criterion_disabled(criterion)
        if criterion == :eval
          raise ConfigurationError, "Coverage criterion :eval only toggles measuring eval'd code; " \
                                    'it cannot carry thresholds or serve as the primary criterion'
        end
        raise_if_criterion_unsupported(criterion)
        return if coverage_criterion_enabled?(criterion)

        raise ConfigurationError, "Coverage criterion #{criterion}, is disabled! " \
                                  "Please enable it first through enable_coverage #{criterion} (if supported)"
      end

      def raise_if_criterion_unsupported(criterion)
        return if SUPPORTED_COVERAGE_CRITERIA.include?(criterion)

        raise ConfigurationError, "Unsupported coverage criterion #{criterion}, " \
                                  "supported values are #{SUPPORTED_COVERAGE_CRITERIA}"
      end
    end
  end
end
