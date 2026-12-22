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
      include ActiveSupport::CurrentAttributes::TestHelper
      include ActiveSupport::ExecutionContext::TestHelper
      include ::ActiveJob::TestHelper if FeatureCheck.has_active_job?
    end
  end
end
