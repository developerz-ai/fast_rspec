# frozen_string_literal: true

module FactoryBot
  # Splits `(*traits, **overrides)` lists that arrive as one array.
  module Arguments
    NONE = {}.freeze

    module_function

    # Removes and returns the trailing options hash. A Hash subclass is a value, not options,
    # unless it says otherwise (ActiveSupport's indifferent hashes do).
    def extract_options!(args)
      last = args.last
      options?(last) ? args.pop : NONE
    end

    def options?(value)
      return true if value.instance_of?(Hash)

      value.is_a?(Hash) && value.respond_to?(:extractable_options?) && value.extractable_options?
    end

    # Always a new plain Hash: the evaluator caches attribute values in it.
    def symbolize_keys(hash)
      result = {}
      hash.each { |key, value| result[key.is_a?(Symbol) || !key.respond_to?(:to_sym) ? key : key.to_sym] = value }
      result
    end
  end
end
