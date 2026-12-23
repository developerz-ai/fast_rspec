# frozen_string_literal: true

module FastRspec
  # Tells Rails about spec/: mail previews, `rails notes` and `rails stats` look in test/ only.
  class SpecDirectories
    def initialize(app)
      @app = app
    end

    def register
      register_previews if @app.config.respond_to?(:action_mailer)
      # Both are loaded by the command that needs them, before it boots the app.
      ::Rails::SourceAnnotationExtractor::Annotation.register_directories('spec') if loaded?(:SourceAnnotationExtractor)
      register_statistics if ::Rails::VERSION::MAJOR >= 8 && loaded?(:CodeStatistics)
    end

    private

    def loaded?(name) = ::Rails.const_defined?(name) && !::Rails.autoload?(name)

    # Only where previews are shown, as Rails autoloads from that directory. The settings are read through
    # the config, not ActionMailer::Base: loading that now would freeze them.
    def register_previews
      options = @app.config.action_mailer
      options.show_previews = ::Rails.env.development? if options.show_previews.nil?
      return unless options.show_previews && options.preview_paths.empty?

      options.preview_paths << ::Rails.root.join('spec/mailers/previews').to_s
    end

    def register_statistics
      ::Rails.root.glob('spec/*/').each do |directory|
        next if directory.glob('**/*_spec.rb').empty?

        name = directory.basename.to_s.singularize.capitalize
        ::Rails::CodeStatistics.register_directory("#{name} specs", directory.to_s, test_directory: true)
      end
    end
  end
end
