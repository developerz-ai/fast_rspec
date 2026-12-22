# frozen_string_literal: true

require 'generators/factory_bot/model/model_generator'

module FactoryBot
  module Generators
    # `rails generate authentication` asks the fixture replacement for a user factory.
    class AuthenticationGenerator < ModelGenerator
      source_root ModelGenerator.source_root

      FixedAttribute = Struct.new(:name, :default)

      private

      def attributes
        [FixedAttribute.new(:email_address, 'user@example.com'), FixedAttribute.new(:password, 'password')]
      end
    end
  end
end
