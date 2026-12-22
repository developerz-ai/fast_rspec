# frozen_string_literal: true

require 'generators/rspec'

module Rspec
  module Generators
    class FeatureGenerator < Base
      spec_option :feature_specs
      class_option :singularize, type: :boolean, default: false, desc: 'Singularize the generated feature'

      def generate_feature_spec
        return unless options[:feature_specs]

        singular = options[:singularize]
        template singular ? 'feature_singular_spec.rb' : 'feature_spec.rb',
                 target_path('features', class_path, "#{singular ? file_name.singularize : file_name}_spec.rb")
      end
    end
  end
end
