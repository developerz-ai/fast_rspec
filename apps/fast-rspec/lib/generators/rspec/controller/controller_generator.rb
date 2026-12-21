# frozen_string_literal: true

require 'generators/rspec'

module Rspec
  module Generators
    class ControllerGenerator < Base
      argument :actions, type: :array, default: [], banner: 'action action'
      class_option :template_engine, desc: 'Template engine to generate view files'
      spec_option :request_specs
      spec_option :controller_specs, default: false
      spec_option :view_specs
      spec_option :routing_specs, default: false

      def generate_request_spec
        return unless options[:request_specs]

        template 'request_spec.rb', target_path('requests', class_path, "#{file_name}_spec.rb")
      end

      def generate_controller_spec
        return unless options[:controller_specs]

        template 'controller_spec.rb', target_path('controllers', class_path, "#{file_name}_controller_spec.rb")
      end

      # `rails destroy` may not name the actions; the directory goes all the same.
      def generate_view_specs
        return if actions.empty? && behavior == :invoke
        return unless options[:view_specs] && options[:template_engine]

        empty_directory target_path('views', file_path)
        actions.each do |action|
          @action = action
          template 'view_spec.rb',
                   target_path('views', file_path, "#{action}.html.#{options[:template_engine]}_spec.rb")
        end
      end

      def generate_routing_spec
        return if actions.empty? || !options[:routing_specs]

        template 'routing_spec.rb', target_path('routing', class_path, "#{file_name}_routing_spec.rb")
      end
    end
  end
end
