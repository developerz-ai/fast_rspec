# frozen_string_literal: true

module SimpleCov
  module Configuration
    # What a `coverage :branch do ... end` block configures.
    class CoverageCriterion
      GroupTarget = Data.define(:name)

      def initialize(config, criterion)
        @config = config
        @criterion = criterion
      end

      # +per+ narrows a limit: `:file` for every file, a path or Regexp for some, `group('Models')`.
      def minimum(percent, per: nil)
        limit_percent(:minimum_coverage, percent, per)
      end

      def maximum(percent)
        limit_percent(:maximum_coverage, percent, nil)
      end

      def exact(percent)
        minimum(percent)
        maximum(percent)
      end

      def maximum_drop(percent)
        limit_percent(:maximum_coverage_drop, percent, nil)
      end

      def maximum_missed(count, per: nil)
        if per.is_a?(GroupTarget)
          raise ConfigurationError, 'maximum_missed does not support `per: group(...)` yet; see docs/Roadmap.md'
        end

        @config.raise_on_invalid_missed({ @criterion => count }, per ? :maximum_missed_per_file : :maximum_missed)
        limits(:maximum_missed, per)[@criterion] = count
      end

      def group(name) = GroupTarget.new(name: name)

      def ignore(*types)
        return @config.ignore_generated(@criterion, types.flatten) if %i[branch method].include?(@criterion)

        raise ConfigurationError,
              "`ignore` is supported for `coverage :branch` and `coverage :method`, not #{@criterion.inspect}"
      end

      def primary = @config.primary_coverage(@criterion)

      def minimum_per_file(percent, only: nil)
        deprecated('minimum_per_file', "minimum #{percent}, per: #{(only || :file).inspect}")
        minimum(percent, per: file_target(only))
      end

      def minimum_per_group(percent, only:)
        deprecated('minimum_per_group', "minimum #{percent}, per: group(#{only.inspect})")
        minimum(percent, per: group(only))
      end

      def maximum_missed_per_file(count, only: nil)
        deprecated('maximum_missed_per_file', "maximum_missed #{count}, per: #{(only || :file).inspect}")
        maximum_missed(count, per: file_target(only))
      end

      private

      def limit_percent(setting, percent, per)
        name = case per
               when nil then setting
               when GroupTarget then :minimum_coverage_by_group
               else :minimum_coverage_by_file
               end
        @config.raise_on_invalid_coverage({ @criterion => percent }, name)
        limits(setting, per)[@criterion] = percent
      end

      # The Hash of criterion => limit that a target's limits are kept in.
      def limits(setting, per)
        by_file = setting == :maximum_missed ? :maximum_missed_per_file : :minimum_coverage_by_file
        case per
        when nil then @config.public_send(setting)
        when :file then @config.public_send(by_file)
        when String, Regexp then @config.public_send(:"#{by_file}_overrides")[per] ||= {}
        when GroupTarget then @config.minimum_coverage_by_group[GroupNames.normalize(per.name)] ||= {}
        else
          raise ConfigurationError,
                "`per:` must be :file, a String path, a Regexp, or group(\"Name\"), got #{per.inspect}"
        end
      end

      def file_target(only)
        return only || :file if only.nil? || only.is_a?(String) || only.is_a?(Regexp)

        raise ConfigurationError, "`only:` must be a String path or Regexp, got #{only.inspect}"
      end

      def deprecated(name, replacement)
        Deprecation.warn("`#{name}` is deprecated. Replace with `#{replacement}`.")
      end
    end
  end
end
