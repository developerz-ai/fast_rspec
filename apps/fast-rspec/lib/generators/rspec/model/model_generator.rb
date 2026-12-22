# frozen_string_literal: true

require 'generators/rspec'

module Rspec
  module Generators
    class ModelGenerator < Base
      argument :attributes, type: :array, default: [], banner: 'field:type field:type'
      class_option :fixture, type: :boolean

      def create_model_spec
        template 'model_spec.rb', target_path('models', class_path, "#{file_name}_spec.rb")
      end

      # factory_bot_rails, for one, writes a factory.
      hook_for :fixture_replacement

      def create_fixture_file
        return if !options[:fixture] || options[:fixture_replacement]

        name = pluralize_table_names? ? plural_file_name : file_name
        template 'fixtures.yml', target_path('fixtures', class_path, "#{name}.yml")
      end
    end
  end
end
