# frozen_string_literal: true

module FastRspec
  module Wiring
    # shoulda-matchers integrated with the frontend and the frameworks in use, and
    # shoulda-context made to work with Rails 8.1.
    module Shoulda
      module_function

      def applies? = defined?(::Shoulda) ? true : false

      # The matchers know; an `integrate` that comes later replaces ours.
      def configured_by_user? = matchers? && !::Shoulda::Matchers.integrations.nil? && reporter_fixed?

      def install!(frontend)
        fix_reporter unless reporter_fixed?
        return unless matchers? && ::Shoulda::Matchers.integrations.nil?

        libraries = self.libraries
        ::Shoulda::Matchers.configure do |config|
          config.integrate do |with|
            with.test_framework frontend
            libraries.each { |library| with.library library }
          end
        end
      end

      def matchers? = defined?(::Shoulda::Matchers) ? true : false

      def libraries
        return [:rails] if defined?(::Rails::Railtie)

        frameworks = { active_model: 'ActiveModel', active_record: 'ActiveRecord' }
        frameworks.select { |_, name| Object.const_defined?(name) }.keys
      end

      # shoulda-context 2.0 replaces the method that prints how to rerun a failed test, and has
      # it call `executable`. Rails 8.1 moved that to the class, so every failure became an error.
      def reporter_fixed?
        return true unless defined?(::Shoulda::Context) && defined?(::Rails::TestUnitReporter)

        ::Rails::TestUnitReporter.method_defined?(:executable) ||
          ::Rails::TestUnitReporter.private_method_defined?(:executable)
      end

      def fix_reporter
        ::Rails::TestUnitReporter.class_eval do
          private

          def executable = self.class.executable
        end
      end
      private_class_method :fix_reporter
    end
  end
end
