# frozen_string_literal: true

require 'generators/rspec'

module Rspec
  module Generators
    class GeneratorGenerator < Base
      spec_option :generator_specs

      def generate_generator_spec
        return unless options[:generator_specs]

        template 'generator_spec.rb', target_path('generator', class_path, "#{file_name}_generator_spec.rb")
      end
    end
  end
end
