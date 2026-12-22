# frozen_string_literal: true

module SimpleCov
  # A setting SimpleCov cannot work with. 0.22 raised RuntimeError.
  class ConfigurationError < RuntimeError; end
end
