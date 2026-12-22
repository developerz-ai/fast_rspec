# frozen_string_literal: true

module RSpec
  module Rails
    # Runs Minitest's lifecycle methods, which Rails modules override and chain with `super`,
    # around each example: before_setup precedes and after_teardown follows every other hook.
    module MinitestLifecycleAdapter
      extend ActiveSupport::Concern

      included { MinitestLifecycleAdapter.add_hooks(self) unless equal?(RSpec::Core::ExampleGroup) }

      # RSpec does not run hooks of the class all groups inherit from.
      def self.add_hooks(group)
        group.around do |example|
          before_setup
          example.run
          after_teardown
        end
        group.before { after_setup }
        group.after { before_teardown }
      end

      def before_setup = nil
      def after_setup = nil
      def before_teardown = nil
      def after_teardown = nil
    end

    # Class-level `setup` and `teardown` as before and after hooks.
    module SetupAndTeardownAdapter
      extend ActiveSupport::Concern

      # Rails' own setup has to be in place before any hook the suite wrote.
      RAILS_SETUP = /\Asetup_(with_controller|fixtures|controller_request_and_response)\z/

      module ClassMethods
        def setup(*names, &block)
          names.each do |name|
            hook = RAILS_SETUP.match?(name) ? :prepend_before : :before
            __send__(hook) { __send__(name) }
          end
          before(&block) if block
        end

        def teardown(*names, &block)
          names.each { |name| after { __send__(name) } }
          after(&block) if block
        end
      end

      # Rails asks test cases for it; an example has no method.
      def method_name = nil
    end

    # What ActiveSupport::Testing::TaggedLogging expects of a test case. Rails logs the `name` of a
    # test with it, where there is one, and an example has none.
    module TaggedLoggingAdapter
      private

      def tagged_logger = nil
    end
  end
end
