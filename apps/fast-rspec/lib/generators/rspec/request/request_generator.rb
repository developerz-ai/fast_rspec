# frozen_string_literal: true

require 'generators/rspec'

module Rspec
  module Generators
    class RequestGenerator < Base
      spec_option :request_specs

      def generate_request_spec
        return unless options[:request_specs]

        template 'request_spec.rb', target_path('requests', "#{name.underscore.pluralize}_spec.rb")
      end
    end
  end
end
