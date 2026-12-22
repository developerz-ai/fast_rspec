# frozen_string_literal: true

require 'generators/rspec'
require 'rails/generators/resource_helpers'

module Rspec
  module Generators
    class ScaffoldGenerator < Base
      include ::Rails::Generators::ResourceHelpers

      argument :attributes, type: :array, default: [], banner: 'field:type field:type'

      class_option :orm, desc: 'ORM used to generate the controller'
      class_option :template_engine, desc: 'Template engine to generate view files'
      class_option :singleton, type: :boolean, desc: 'Supply to create a singleton controller'
      class_option :api, type: :boolean, desc: 'Skip specs unnecessary for API-only apps'
      spec_option :controller_specs, default: false
      spec_option :request_specs
      spec_option :view_specs
      spec_option :helper_specs
      spec_option :routing_specs

      # Forms and routes have no value for these a spec could spell out.
      TEMPORAL_TYPES = %i[datetime timestamp time date].freeze
      NUMERIC_TYPES = %i[integer float].freeze

      def initialize(args, *)
        @resource_name = args.first.to_s
        super
      end

      def generate_controller_spec
        return unless options[:controller_specs]

        template "#{api_prefix}controller_spec.rb", spec_path('controllers', '_controller')
      end

      def generate_request_spec
        return unless options[:request_specs]

        template "#{api_prefix}request_spec.rb", spec_path('requests')
      end

      def generate_view_specs
        return if options[:api] || !options[:view_specs] || !options[:template_engine]

        views = options[:singleton] ? %w[edit new show] : %w[edit index new show]
        views.each do |view|
          template "#{view}_spec.rb",
                   target_path('views', controller_file_path, "#{view}.html.#{options[:template_engine]}_spec.rb")
        end
      end

      def generate_routing_spec
        return unless options[:routing_specs]

        template 'routing_spec.rb', spec_path('routing', '_routing')
      end

      private

      def api_prefix = options[:api] ? 'api_' : ''

      def spec_path(directory, suffix = '')
        target_path(directory, controller_class_path, "#{controller_file_name}#{suffix}_spec.rb")
      end

      # 'admin/post': what `rails generate scaffold admin/posts` names the form's parameters.
      def ns_file_name
        namespace, name = split_resource_name
        namespace ? "#{namespace}_#{name.singularize.underscore}" : file_name
      end

      # 'admin/posts': the directory of the views.
      def ns_table_name
        namespace, name = split_resource_name
        namespace ? "#{namespace}/#{name.tableize}" : table_name
      end

      def split_resource_name
        *namespace, name = @resource_name.split(%r{/|::})
        [namespace.map(&:underscore).join('/').presence, name]
      end

      def output_attributes = attributes.reject { |attribute| TEMPORAL_TYPES.include?(attribute.type) }

      # `title: "MyString", views: 1` for a call or a hash.
      def attribute_list = output_attributes.map { |attribute| "#{attribute.name}: #{yield(attribute)}" }.join(', ')

      def default_attributes = attribute_list { |attribute| attribute.default.inspect }

      def distinct_attributes = attribute_list { |attribute| value_for(attribute) }

      def creation(attribute_list, method = 'create!')
        "#{class_name}.#{method}#{"(#{attribute_list})" if attribute_list.present?}"
      end

      def form_field(attribute)
        name = attribute.respond_to?(:column_name) ? attribute.column_name : attribute.name
        %("#{attribute.input_type}[name=?]", "#{ns_file_name}[#{name}]")
      end

      def value_for(attribute) = raw_value_for(attribute).inspect

      # Numbers differ, so that finding one on a page tells which attribute it is.
      def raw_value_for(attribute)
        case attribute.type
        when :string then attribute.name.titleize
        when :integer, :float then attribute.default + numeric_attributes.index(attribute) + 1
        else attribute.default
        end
      end

      def numeric_attributes = attributes.select { |attribute| NUMERIC_TYPES.include?(attribute.type) }

      def show_helper(resource = file_name) = "#{singular_route_name}_url(#{resource})"

      def unprocessable_status = Rack::RELEASE < '3.1' ? ':unprocessable_entity' : ':unprocessable_content'
    end
  end
end
