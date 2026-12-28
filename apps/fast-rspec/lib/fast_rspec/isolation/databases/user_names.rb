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

        # A program that a test starts reads the file again, which may add the number to what a variable says. Returns
        # the changes to the environment, of the ones given, with which that ends at the worker's `databases`, here by
        # the names of their configurations.
        def agree(changes, id, databases)
          return changes if changes.empty? || !mentioned?

          text = File.read(file)
          used, others = changes.partition { |variable, _| text.include?(variable) }.map(&:to_h)
          closed = changes.merge(used.transform_values { |value| Urls.closed(value) })
          found = [changes, others, closed].find { |candidate| leads_to?(databases, id, candidate) }
          return found if found

          Isolation.debug('a program that a test starts finds another database than the worker, as database.yml has ' \
                          'TEST_ENV_NUMBER in it')
          changes
        end

        private

        def leads_to?(databases, id, changes)
          found = read(id, changes)
          databases.all? { |name, database| same?(database, found[name]) }
        rescue StandardError => e # what the file makes of it is no URL, say
          Isolation.debug("database.yml cannot be read with other variables: #{e.message}")
          false
        end

        # The path of a file may be written in several ways.
        def same?(one, other) = one == other || [one, other].map { |name| SQLite.path(name) }.uniq.one?

        def for_worker(id) = @names[id] ||= read(id)

        def mentioned? = File.file?(file) && File.read(file).include?('TEST_ENV_NUMBER')

        def file
          return DEFAULT_FILE unless rails?

          ::Rails.application.config.paths['config/database'].existent.first || DEFAULT_FILE
        end

        def rails? = defined?(::Rails.application) && ::Rails.application ? true : false

        def read(id, changes = {})
          changes = changes.merge('TEST_ENV_NUMBER' => Runner::Worker.env_number(id))
          previous = changes.to_h { |variable, _| [variable, ENV.fetch(variable, nil)] }
          ENV.update(changes)
          configurations = ::ActiveRecord::DatabaseConfigurations.new(raw)
          configurations.configs_for(env_name: @env_name, include_hidden: true).to_h { |c| [c.name, c.database] }
        ensure
          ENV.update(previous)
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
