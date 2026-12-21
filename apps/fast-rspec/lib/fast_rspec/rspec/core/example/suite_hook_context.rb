# frozen_string_literal: true

module RSpec
  module Core
    # Stands in for the example while `before(:suite)` and `after(:suite)` hooks run.
    class SuiteHookContext < Example
      def initialize(hook_description, reporter)
        super(AnonymousExampleGroup, hook_description, {})
        @example_group_instance = AnonymousExampleGroup.new
        @reporter = reporter
      end

      def set_exception(exception) # rubocop:disable Naming/AccessorMethodName -- upstream's name
        reporter.notify_non_example_exception(exception, "An error occurred in #{description}.")
        RSpec.world.wants_to_quit = true
      end
    end
  end
end
