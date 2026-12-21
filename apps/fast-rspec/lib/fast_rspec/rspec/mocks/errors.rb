# frozen_string_literal: true

module RSpec
  module Mocks
    # The first and its kin descend from Exception so that a bare `rescue` in the code under
    # test cannot swallow a failed expectation.
    class MockExpectationError < Exception # rubocop:disable Lint/InheritException
    end

    class ExpiredTestDoubleError < MockExpectationError
    end

    class MockExpectationAlreadyInvokedError < Exception # rubocop:disable Lint/InheritException
    end

    class OutsideOfExampleError < StandardError
    end

    class CannotSupportArgMutationsError < StandardError
    end

    class UnsupportedMatcherError < StandardError
    end

    class NegationUnsupportedError < StandardError
    end

    class VerifyingDoubleNotDefinedError < StandardError
    end
  end
end
