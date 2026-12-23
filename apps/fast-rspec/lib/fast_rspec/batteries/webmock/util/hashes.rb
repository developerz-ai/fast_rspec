# frozen_string_literal: true

module WebMock
  # Rejects misspelled options where they are written.
  class HashValidator
    def initialize(hash)
      @hash = hash
    end

    def validate_keys(*valid_keys)
      valid_keys.flatten!
      unknown = @hash.keys.find { |key| !valid_keys.include?(key) }
      return if unknown.nil?

      raise ArgumentError, "Unknown key: #{unknown.inspect}. Valid keys are: #{valid_keys.map(&:inspect).join(', ')}"
    end
  end

  module Util
    class HashKeysStringifier
      class << self
        def stringify_keys!(object, options = {})
          case object
          when Array
            options[:deep] ? object.map { |element| stringify_keys!(element, options) } : object.dup
          when Hash
            object.to_h do |key, value|
              [key.is_a?(Symbol) ? key.to_s : key, options[:deep] ? stringify_keys!(value, options) : value]
            end
          else
            options[:deep] ? stringify_matcher(object, options) : object
          end
        end

        private

        # A parsed body or query has string keys at every level.
        def stringify_matcher(object, options)
          return object unless NestedMatchers.partial?(object)

          NestedMatchers.map(object) { |expected| stringify_keys!(expected, options) }
        end
      end
    end

    # Form encoding has only strings, so `{ a: 1 }` has to equal `a=1`. rspec-mocks' partial hashes come out
    # as copies that a list of stubs can show.
    class ValuesStringifier
      def self.stringify_values(value)
        case value
        when Numeric, true, false then value.to_s
        when Hash then value.transform_values { |nested| stringify_values(nested) }
        when Array then value.map { |nested| stringify_values(nested) }
        else
          return value unless NestedMatchers.partial?(value)

          NestedMatchers.readable(NestedMatchers.map(value) { |expected| stringify_values(expected) })
        end
      end
    end
  end
end
