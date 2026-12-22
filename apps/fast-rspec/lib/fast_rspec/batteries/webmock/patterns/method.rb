# frozen_string_literal: true

module WebMock
  class MethodPattern
    def initialize(pattern)
      @pattern = pattern.respond_to?(:to_sym) ? pattern.to_sym.downcase : pattern
    end

    def matches?(method) = @pattern == method || @pattern == :any

    def to_s = @pattern.to_s
  end
end
