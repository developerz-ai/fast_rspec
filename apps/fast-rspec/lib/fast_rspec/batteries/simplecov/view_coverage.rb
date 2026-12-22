# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # `cover_views`: ActionView compiles a template to Ruby when it is first rendered, which eval
  # coverage measures. Those that no test renders are compiled here, so they count as missed.
  module ViewCoverage
    module_function

    def compile_unrendered
      return unless Coverage.running? && defined?(::ActionView::Template)

      measured = Coverage.peek_result
      UnloadedFiles.find(::SimpleCov.view_globs).each { |path| compile(path) unless measured.key?(path) }
    end

    # As ActionView would, but into a module nobody uses.
    def compile(path)
      name, *_, format, extension = File.basename(path).split('.')
      handler = handler_for(extension) or return
      format = format == name ? nil : format.to_sym
      ::ActionView::Template.new(File.binread(path), path, handler, locals: [], format: format)
                            .send(:compile, Module.new)
    rescue StandardError, ScriptError => e
      warn "[SimpleCov]: Skipping #{path}, which did not compile (#{e.class})"
    end

    # nil for a language nothing has registered.
    def handler_for(extension)
      return unless ::ActionView::Template::Handlers.extensions.map(&:to_s).include?(extension)

      ::ActionView::Template.handler_for_extension(extension)
    end
    private_class_method :compile, :handler_for
  end
end
