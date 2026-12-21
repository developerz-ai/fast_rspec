# frozen_string_literal: true

module WebMock
  # How a failed assertion is raised; each test framework integration sets its own class.
  class AssertionFailure
    @error_class = RuntimeError

    class << self
      attr_accessor :error_class

      def failure(message) = raise(error_class, message)
    end
  end
end
