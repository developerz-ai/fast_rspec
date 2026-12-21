# frozen_string_literal: true

require 'generators/rspec'

module Rspec
  module Generators
    class JobGenerator < Base
      def create_job_spec
        template 'job_spec.rb.erb', target_path('jobs', class_path, "#{with_suffix(file_name, '_job')}_spec.rb")
      end
    end
  end
end
