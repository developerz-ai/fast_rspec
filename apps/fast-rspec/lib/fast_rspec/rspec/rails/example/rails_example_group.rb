# frozen_string_literal: true

require 'active_support/current_attributes/test_helper'
require 'active_support/execution_context/test_helper'

module RSpec
  module Rails
    # What every spec type shares: Minitest's lifecycle, fixtures, and no state left behind in
    # CurrentAttributes, the execution context or the job queue.
    module RailsExampleGroup
      extend ActiveSupport::Concern
      include SetupAndTeardownAdapter
      include MinitestLifecycleAdapter
      include MinitestAssertionAdapter
      include FixtureSupport
      include TaggedLoggingAdapter
      include ::ActiveJob::TestHelper if FeatureCheck.has_active_job?

      # The executor resets them as well, and outside of the configuration's `around` hooks, which may set some.
      included do
        unless Configuration.executor_around_test_case?
          include ActiveSupport::CurrentAttributes::TestHelper
          include ActiveSupport::ExecutionContext::TestHelper
        end
      end
    end
  end
end
