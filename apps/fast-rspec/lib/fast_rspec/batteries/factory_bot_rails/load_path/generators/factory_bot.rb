# frozen_string_literal: true

require 'rails/generators/named_base'

module FactoryBot
  module Generators
    # Naming shared by the factory generators.
    class Base < ::Rails::Generators::NamedBase
      private

      def factory_name = class_name.gsub('::', '').underscore

      # Needed only when the factory name does not lead back to the class.
      def explicit_class_option
        ", class: '#{class_name}'" unless class_name.underscore == factory_name
      end
    end
  end
end
