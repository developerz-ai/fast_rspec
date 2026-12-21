# frozen_string_literal: true

require 'rails/generators'
require 'rails/generators/named_base'
require 'rspec/core'
require 'rspec/rails/feature_check'
require 'generators/rspec/generated_attribute'

module Rspec
  # `rails generate rspec:<type>`. Rails calls these from its own generators too, so that
  # `rails generate model` writes a spec instead of a test. An app overrides a template by
  # putting one of the same name in lib/templates/rspec/<type>/.
  module Generators
    class Base < ::Rails::Generators::NamedBase
      include RSpec::Rails::FeatureCheck

      class << self
        def source_root(path = nil)
          @source_root = path if path
          @source_root ||= File.expand_path("rspec/#{generator_name}/templates", __dir__)
        end

        # RSpec's settings as the project's .rspec has them.
        def configuration
          Base.instance_eval do
            @configuration ||= RSpec.configuration.tap do |config|
              RSpec::Core::ConfigurationOptions.new([]).configure(config)
            end
          end
        end

        private

        # An option that turns a kind of spec off or on, as `--no-view-specs`.
        def spec_option(name, default: true)
          class_option name, type: :boolean, default: default, desc: "Generate #{name.to_s.tr('_', ' ')}"
        end
      end

      private

      # Below the spec directory, which `--default-path` in .rspec can move.
      def target_path(*parts) = File.join(self.class.configuration.default_path, *parts)

      # 'user' and 'user_job' both name UserJob.
      def with_suffix(name, suffix) = name.end_with?(suffix) ? name : "#{name}#{suffix}"
    end
  end
end
