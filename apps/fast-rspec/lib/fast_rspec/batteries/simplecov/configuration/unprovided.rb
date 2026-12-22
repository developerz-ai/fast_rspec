# frozen_string_literal: true

module SimpleCov
  module Configuration
    # Settings of simplecov 1.x for parts that are not here. A suite with them still runs and gets
    # its coverage, and is told what it does not get.
    module Unprovided
      # Which test covers which line.
      def track_tests(enabled = nil, granularity: nil) # rubocop:disable Lint/UnusedMethodArgument -- upstream's signature
        not_provided('track_tests', 'the report does not tell which test covered a line') unless enabled == false
        false
      end

      def track_tests? = false

      # A runner wraps each of its tests in this.
      def track_test(_id) = yield

      def production_coverage(path = nil)
        not_provided('production_coverage', 'the report leaves production coverage out') if path
      end
      alias production_coverage= production_coverage

      private

      def not_provided(name, consequence)
        warn "fast_rspec's SimpleCov has no `#{name}`: #{consequence}."
      end
    end
  end
end
