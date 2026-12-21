# frozen_string_literal: true

require 'generators/rspec'

module Rspec
  module Generators
    class HelperGenerator < Base
      spec_option :helper_specs

      def generate_helper_spec
        return unless options[:helper_specs]

        template 'helper_spec.rb', target_path('helpers', class_path, "#{file_name}_helper_spec.rb")
      end
    end
  end
end
