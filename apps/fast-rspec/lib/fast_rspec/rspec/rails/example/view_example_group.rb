# frozen_string_literal: true

require_relative '../view_assigns'
require_relative '../view_spec_methods'

module RSpec
  module Rails
    # `type: :view`: renders the template the group is named after.
    module ViewExampleGroup
      extend ActiveSupport::Concern
      include RailsExampleGroup
      include ::ActionView::TestCase::Behavior
      include ViewAssigns
      include Matchers::RenderTemplate

      # Equal stubs share a resolver, and with it the compiled templates.
      module StubResolverCache
        @resolvers = {}
        @lock = Mutex.new

        def self.resolver_for(templates)
          @lock.synchronize { @resolvers[templates] ||= ::ActionView::FixtureResolver.new(templates) }
        end
      end

      # Splits 'posts/index.en.html+phone.erb' into what `render` wants to know.
      class TemplateName
        def self.pattern
          formats = Regexp.union(::ActionView::Template::Types.symbols.map(&:to_s))
          handlers = Regexp.union(::ActionView::Template::Handlers.extensions.map(&:to_s))
          /\A(?<template>.*?)(?:\.(?<locales>[a-z]{2}(?:-[A-Z]{2})?))??
              (?:\.(?<formats>#{formats}))??(?:\+(?<variants>[^.]*))??(?:\.(?<handlers>#{handlers}))?\z/x
        end

        def self.render_options(name)
          parts = pattern.match(name).named_captures(symbolize_names: true).compact
          parts.to_h { |part, value| [part, part == :template ? value : [value.to_sym]] }
        end
      end

      module ClassMethods
        # 'admin/posts/show' → Admin::PostsHelper, if there is one.
        def _default_helper
          directory = File.dirname(metadata[:description])
          "#{directory.camelize}Helper".safe_constantize unless directory == '.'
        end

        def _default_helpers
          [_default_helper, 'ApplicationHelper'.safe_constantize].compact
        end
      end

      module ExampleMethods
        extend ActiveSupport::Concern

        included do
          include ::Rails.application.routes.url_helpers
          include ::Rails.application.routes.mounted_helpers
        end

        # Without arguments, or with nothing but `locals:`, renders the described template.
        def render(options = {}, local_assigns = {}, &)
          if options.is_a?(Hash) && (options.empty? || options.keys == [:locals])
            options = options.merge(TemplateName.render_options(_default_file_to_render))
          end
          super
        end

        # The view, to stub helper methods on.
        def view = _view

        def template
          RSpec.deprecate('template', replacement: 'view')
          view
        end

        # Shadows templates, partials mostly: `stub_template 'posts/_post.html.erb' => 'stub'`.
        def stub_template(templates)
          controller.prepend_view_path(StubResolverCache.resolver_for(templates))
        end

        def params = controller.params

        # What was rendered, for matchers written against a response.
        def response
          rendered.define_singleton_method(:body) { self } unless rendered.respond_to?(:body)
          rendered
        end

        private

        def _controller_path = _default_file_to_render.rpartition('/').first

        def _inferred_action = _default_file_to_render.rpartition('/').last.split('.').first

        def _include_controller_helpers
          helpers = controller._helpers
          view.singleton_class.include(helpers) unless view.singleton_class.include?(helpers)
        end

        # Makes the test controller look like the one that would render this template.
        def _prepare_controller
          action = _inferred_action
          route = { controller: _controller_path }
          route[:action] = action unless action.start_with?('_')

          controller.controller_path = _controller_path
          _route_request(controller.request, route)
          ViewSpecMethods.add_to(controller.singleton_class)
        end

        def _route_request(request, route)
          request.path_parameters = request.path_parameters.reverse_merge(route)
          request.path = ViewPathBuilder.new(::Rails.application.routes).path_for(request.path_parameters)
        end
      end

      included do
        include ExampleMethods

        helper(*_default_helpers)

        let(:_default_file_to_render) { |example| example.example_group.top_level_description }

        before do
          _include_controller_helpers
          # Rails takes the first prefix for the controller's path. The list may be frozen.
          view.lookup_context.prefixes = [_controller_path, *view.lookup_context.prefixes]
          _prepare_controller
        end
      end
    end
  end
end
