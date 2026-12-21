# frozen_string_literal: true

require 'minitest'
require 'minitest/test'
require_relative '../webmock'

module WebMock
  # `WebMock::API` for Minitest: its assertions count as assertions.
  module MinitestSupport
    include API

    private

    def assert_request_requested(...)
      self.assertions += 1
      super
    end

    def assert_request_not_requested(...)
      self.assertions += 1
      super
    end
  end
end

WebMock.enable!

Minitest::Test.class_eval do
  include WebMock::MinitestSupport

  # In `teardown` itself: a test class that overrides it without `super` keeps its stubs, which
  # suites written against upstream may rely on.
  alias_method :teardown_without_webmock, :teardown

  def teardown_with_webmock
    teardown_without_webmock
    WebMock.reset!
  end
  alias_method :teardown, :teardown_with_webmock
end

WebMock::AssertionFailure.error_class = Minitest::Assertion
