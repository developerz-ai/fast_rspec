# frozen_string_literal: true

require_relative 'view_path_builder'

module RSpec
  module Rails
    # Gives a controller class `extra_params`, for views whose path needs more parameters than
    # the template name tells: `controller.extra_params = { id: post.id }`.
    module ViewSpecMethods
      NAMES = %i[extra_params extra_params=].freeze

      module_function

      def add_to(klass)
        return if NAMES.all? { |name| klass.method_defined?(name) }

        klass.class_eval do
          def extra_params=(params)
            @extra_params = params
            # URL helpers of the view take from these what they are not given.
            request.path_parameters = params.merge(request.path_parameters)
            request.path = ViewPathBuilder.new(::Rails.application.routes).path_for(request.path_parameters)
          end

          # A frozen copy: changing it in place would leave the path behind.
          def extra_params = (@extra_params || {}).dup.freeze
        end
      end

      def remove_from(klass)
        NAMES.each { |name| klass.undef_method(name) if klass.method_defined?(name) }
      end
    end
  end
end
