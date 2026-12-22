# frozen_string_literal: true

require 'generators/rspec'

module Rspec
  module Generators
    class SystemGenerator < Base
      spec_option :system_specs

      def generate_system_spec
        return unless options[:system_specs]

        template 'system_spec.rb', target_path('system', class_path, "#{table_name}_spec.rb")
      end
    end
  end
end
