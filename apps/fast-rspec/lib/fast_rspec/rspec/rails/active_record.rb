# frozen_string_literal: true

module RSpec
  module Rails
    # What RSpec has to know about models. It waits for the suite to start, by when the app has
    # loaded ActiveRecord if it is going to.
    module ActiveRecordConfiguration
      def self.initialize_activerecord_configuration(config)
        config.before(:suite) do
          next unless defined?(::ActiveRecord::Base)

          ActiveRecordConfiguration.define_attributes_for_doubles
          ActiveRecordConfiguration.add_should_to_associations
        end
      end

      # Models define their attribute methods on first use. A verifying double has to see them
      # earlier, or it would reject stubbing an attribute.
      def self.define_attributes_for_doubles
        return unless defined?(::RSpec::Mocks) && ::RSpec::Mocks.respond_to?(:configuration)

        ::RSpec::Mocks.configuration.when_declaring_verifying_double do |reference|
          model = reference.target
          next unless model.is_a?(Class) && model < ::ActiveRecord::Base

          model.define_attribute_methods unless model.abstract_class?
        end
      end

      # The proxy passes unknown methods on to the records, `should` included.
      def self.add_should_to_associations
        matchers = ::RSpec::Matchers.configuration
        return unless matchers.respond_to?(:syntax) && matchers.syntax.include?(:should)

        matchers.add_should_and_should_not_to(::ActiveRecord::Associations::CollectionProxy)
      end

      initialize_activerecord_configuration(RSpec.configuration)
    end
  end
end
