# frozen_string_literal: true

module FastRspec
  module Isolation
    module Databases
      # Suites that already ran under parallel_tests name their databases in database.yml, with
      # ERB on TEST_ENV_NUMBER. The file was read in the parent, so it is read again as each
      # worker would see it, and the names it gives are used as they are.
      class UserNames
        DEFAULT_FILE = 'config/database.yml'

        def initialize(env_name)
          @env_name = env_name
          @names = {}
          @configured = mentioned? ? for_worker(0).reject { |name, database| for_worker(1)[name] == database }.keys : []
        end

        # The user's name for a worker's copy of a configured database; nil when it is ours to choose.
        def [](config_name, id) = (for_worker(id)[config_name] if @configured.include?(config_name))

        private

        def for_worker(id) = @names[id] ||= read(id)

        def mentioned? = File.file?(file) && File.read(file).include?('TEST_ENV_NUMBER')

        def file
          return DEFAULT_FILE unless rails?

          ::Rails.application.config.paths['config/database'].existent.first || DEFAULT_FILE
        end

        def rails? = defined?(::Rails.application) && ::Rails.application ? true : false

        def read(id)
          previous = ENV.fetch('TEST_ENV_NUMBER', nil)
          ENV['TEST_ENV_NUMBER'] = Runner::Worker.env_number(id)
          configurations = ::ActiveRecord::DatabaseConfigurations.new(raw)
          configurations.configs_for(env_name: @env_name, include_hidden: true).to_h { |c| [c.name, c.database] }
        ensure
          ENV['TEST_ENV_NUMBER'] = previous
        end

        def raw
          return ::Rails.application.config.database_configuration if rails?

          require 'erb'
          require 'yaml'
          YAML.safe_load(ERB.new(File.read(file)).result, aliases: true)
        end
      end
    end
  end
end
