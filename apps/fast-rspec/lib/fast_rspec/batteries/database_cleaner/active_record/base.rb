# frozen_string_literal: true

require 'fast_rspec/batteries/database_cleaner/strategy'

module DatabaseCleaner
  module ActiveRecord
    class << self
      attr_writer :config_file_location

      def config_file_location = @config_file_location ||= "#{Dir.pwd}/config/database.yml"
    end

    # Finds the connection a strategy works on: the default one, a model's, or one named in
    # database.yml.
    class Base < DatabaseCleaner::Strategy
      attr_writer :connection_hash

      def self.migration_table_name
        pool = ::ActiveRecord::Base.connection_pool
        # Rails 7.1 still keeps it on the connection.
        (pool.respond_to?(:schema_migration) ? pool : ::ActiveRecord::Base.connection).schema_migration.table_name
      end

      def self.exclusion_condition(column)
        "#{column} <> '#{migration_table_name}' " \
          "AND #{column} <> '#{::ActiveRecord::Base.internal_metadata_table_name}'"
      end

      # Read when it is needed rather than when `db` is set: isolation renames a worker's
      # databases after the suite has been configured.
      def connection_hash = @connection_hash || (named_config if db != :default && db.is_a?(Symbol))

      def connection_class
        return db unless db.is_a?(Symbol)
        return ::ActiveRecord::Base unless (config = connection_hash)

        @connection_class ||= connected_model(config) || establish_connection(config)
      end

      private

      def named_config
        config = ::ActiveRecord::Base.configurations&.configs_for(name: db.to_s)
        config ? config.configuration_hash : config_file[db.to_s]
      end

      def config_file
        path = DatabaseCleaner::ActiveRecord.config_file_location
        return {} unless File.file?(path)

        require 'erb'
        require 'yaml'
        YAML.safe_load(ERB.new(File.read(path)).result, aliases: true) || {}
      end

      # Reusing the connection of a model of that database sees its open transaction.
      def connected_model(config)
        database = config[:database] || config['database']
        ::ActiveRecord::Base.descendants.find do |model|
          pool_config = model.connection_pool.db_config
          pool_config.name == db.to_s || pool_config.database == database
        rescue ::ActiveRecord::ConnectionNotEstablished
          false
        end
      end

      def establish_connection(config)
        ::ActiveRecord::Base.establish_connection(config)
        ::ActiveRecord::Base
      end

      def lease_connection
        owner = connection_class
        owner.respond_to?(:lease_connection) ? owner.lease_connection : owner.connection
      end

      def release_connection = connection_class.connection_pool.release_connection
    end
  end
end
