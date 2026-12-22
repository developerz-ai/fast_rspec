# frozen_string_literal: true

require 'action_view/testing/resolvers'

module RSpec
  module Rails
    # Controller specs check which template is rendered, not its contents: unless `render_views`
    # is on, every template the controller can find is swapped for an empty one.
    module ViewRendering
      extend ActiveSupport::Concern

      attr_accessor :controller
      private :controller=

      module ClassMethods
        def render_views(enabled = true) # rubocop:disable Style/OptionalBooleanParameter -- upstream's signature
          @render_views = enabled
        end

        # The closest group that said so, else the global setting.
        def render_views?
          return @render_views if defined?(@render_views)

          superclass.respond_to?(:render_views?) ? superclass.render_views? : RSpec.configuration.render_views?
        end
      end

      # ActionController::Metal has no views to leave out.
      def render_views? = self.class.render_views? || !controller.class.respond_to?(:view_paths)

      # Compiles to an empty string.
      class EmptyTemplateHandler
        def self.call(_template, _source = nil)
          ::Rails.logger.info('  Template rendering was prevented by rspec-rails. ' \
                              'Use `render_views` to verify rendered view contents if necessary.')
          '""'
        end
      end

      # Finds what the original resolver finds, with the contents taken out.
      module EmptyTemplateResolver
        def self.build(path)
          path.is_a?(::ActionView::Resolver) ? ResolverDecorator.new(path) : FileSystemResolver.new(path)
        end

        def self.empty(template)
          ::ActionView::Template.new('', template.identifier, EmptyTemplateHandler,
                                     virtual_path: template.virtual_path, format: template.format, locals: [])
        end

        # Has to be a Resolver for ActionView to accept it, and to leave every call to the
        # resolver it stands for, which may have methods of its own.
        class ResolverDecorator < ::ActionView::Resolver
          (::ActionView::Resolver.instance_methods - Object.instance_methods).each { |name| undef_method(name) }
          (::ActionView::Resolver.methods - Object.methods).each { |name| singleton_class.undef_method(name) }

          def initialize(resolver) # rubocop:disable Lint/MissingSuper -- it holds no templates of its own
            @resolver = resolver
          end

          def respond_to_missing?(name, include_private = false)
            @resolver.respond_to?(name, include_private)
          end

          def method_missing(...)
            strip(@resolver.public_send(...))
          end

          private

          def strip(result)
            case result
            when ::ActionView::Template then EmptyTemplateResolver.empty(result)
            when Array then result.all?(::ActionView::Template) ? result.map { |found| strip(found) } : result
            else result
            end
          end
        end

        class FileSystemResolver < ::ActionView::FileSystemResolver
          def find_all(...) = super.map { |template| EmptyTemplateResolver.empty(template) }
        end
      end

      # The controller finds empty templates, as do the paths it adds while it handles the
      # request. Its class keeps its paths: examples on other threads may share it.
      module EmptyTemplates
        # Rails' own variable, which it keeps out of the assigns a view gets.
        # rubocop:disable-next Naming/MemoizedInstanceVariableName
        def lookup_context
          @_lookup_context ||= ::ActionView::LookupContext.new(
            self.class._view_paths.map { |resolver| ViewRendering.cached_empty_resolver(resolver) },
            details_for_lookup, _prefixes
          )
        end

        def prepend_view_path(paths) = super(empty_resolvers(paths))

        def append_view_path(paths) = super(empty_resolvers(paths))

        private

        def empty_resolvers(paths) = Array(paths).map { |path| EmptyTemplateResolver.build(path) }
      end

      # Resolvers cache the templates they find; keeping the decorated ones keeps that cache.
      RESOLVER_CACHE = {}.compare_by_identity
      RESOLVER_LOCK = Mutex.new

      def self.cached_empty_resolver(resolver)
        RESOLVER_LOCK.synchronize { RESOLVER_CACHE[resolver] ||= EmptyTemplateResolver.build(resolver) }
      end

      included do
        before { controller.extend(EmptyTemplates) unless render_views? }
      end
    end
  end
end
