# frozen_string_literal: true

require 'generators/factory_bot'

module FactoryBot
  module Generators
    # `rails generate factory_bot:model NAME [field:type ...]`
    class ModelGenerator < Base
      source_root File.expand_path('templates', __dir__)

      argument :attributes, type: :array, default: [], banner: 'field:type field:type'
      class_option :dir, type: :string, default: 'test/factories',
                         desc: 'The directory or file root where factories belong'
      class_option :suffix, type: :string, default: nil, desc: 'Suffix to add factory file'

      # A project with a single factories.rb gets the factory added there.
      def create_fixture_file
        shared_file = "#{options[:dir]}.rb"
        if File.exist?(File.expand_path(shared_file, destination_root))
          insert_into_file(shared_file, factory_definition, after: "FactoryBot.define do\n")
        else
          template('factories.erb', File.join(options[:dir], "#{filename}.rb"))
        end
      end

      private

      def factory_definition
        lines = attributes.map { |attribute| "    #{attribute.name} { #{attribute.default.inspect} }\n" }
        "  factory :#{factory_name}#{explicit_class_option} do\n#{lines.join}  end\n\n"
      end

      def filename
        custom_name = factory_bot_options[:filename_proc]
        return custom_name.call(table_name) if custom_name

        suffix = factory_bot_options[:suffix] || options[:suffix]
        [File.join(class_path, plural_name), suffix].compact.join('_')
      end

      def factory_bot_options
        ::FactoryBotRails::Railtie.config.app_generators.options[:factory_bot] || {}
      end
    end
  end
end
