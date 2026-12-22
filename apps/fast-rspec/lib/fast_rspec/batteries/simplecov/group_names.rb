# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  module GroupNames
    # Holds the files no group claimed.
    UNGROUPED = 'Ungrouped'

    module_function

    def normalize(name)
      return name.to_s if name.is_a?(String) || name.is_a?(Symbol)

      raise ConfigurationError, "Group names must be Strings, got #{name.inspect} (#{name.class})"
    end

    # Returns the groups, by name.
    def validate!(groups)
      return groups unless groups.key?(UNGROUPED)

      raise ConfigurationError, "#{UNGROUPED.inspect} is reserved for files that do not match a configured group"
    end
  end
end
