# frozen_string_literal: true

require 'generators/rspec'

module Rspec
  module Generators
    class MailerGenerator < Base
      argument :actions, type: :array, default: [], banner: 'method method'

      def generate_mailer_spec
        template 'mailer_spec.rb', target_path('mailers', class_path, "#{mailer_file}_spec.rb")
      end

      # The body each mail is expected to have.
      def generate_fixtures_files
        actions.each do |action|
          @action = action
          @path = File.join(file_path, action)
          template 'fixture', target_path('fixtures', @path)
        end
      end

      def generate_preview_files
        return unless RSpec::Rails::FeatureCheck.has_action_mailer_preview?

        template 'preview.rb', target_path('mailers/previews', class_path, "#{mailer_file}_preview.rb")
      end

      private

      def mailer_file = with_suffix(file_name, '_mailer')

      def mailer_class = with_suffix(class_name, 'Mailer')
    end
  end
end
