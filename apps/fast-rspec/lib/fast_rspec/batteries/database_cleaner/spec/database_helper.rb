# frozen_string_literal: true

require 'fileutils'
require 'yaml'

module DatabaseCleaner
  module Spec
    # Creates and drops the `users` and `agents` tables adapter suites test against.
    # Subclasses supply `establish_connection` and set @connection.
    class DatabaseHelper < Struct.new(:db)
      ID_COLUMNS = {
        sqlite3: 'id INTEGER PRIMARY KEY AUTOINCREMENT',
        mysql2: 'id INTEGER PRIMARY KEY AUTO_INCREMENT',
        trilogy: 'id INTEGER PRIMARY KEY AUTO_INCREMENT',
        postgres: 'id SERIAL PRIMARY KEY'
      }.freeze

      attr_reader :connection

      def self.with_all_dbs
        %i[mysql2 sqlite3 postgres trilogy].each { |db| yield new(db) }
      end

      def setup
        create_db
        establish_connection
        load_schema
      end

      def teardown = drop_db

      private

      def establish_connection(_config = default_config) = raise(NotImplementedError)

      def create_db
        case db
        when :sqlite3 then nil
        when :postgres
          establish_connection(default_config.merge('database' => 'postgres'))
          create_postgres_db
        else
          establish_connection(default_config.merge('database' => nil))
          connection.execute("CREATE DATABASE IF NOT EXISTS #{default_config['database']}")
        end
      end

      def create_postgres_db
        connection.execute("CREATE DATABASE #{default_config['database']}")
      rescue StandardError => e
        raise unless e.message.include?('already exists')
      end

      def load_schema
        connection.execute("CREATE TABLE IF NOT EXISTS users (#{ID_COLUMNS.fetch(db)}, name INTEGER)")
        connection.execute('CREATE TABLE IF NOT EXISTS agents (name INTEGER)')
      end

      def drop_db
        case db
        when :sqlite3
          FileUtils.rm_f(default_config['database'])
        when :postgres # it cannot drop the database it is connected to
          %w[users agents].each { |table| connection.execute("DROP TABLE IF EXISTS #{table}") }
        else
          connection.execute("DROP DATABASE IF EXISTS #{default_config['database']}")
        end
      end

      def db_config = @db_config ||= YAML.load_file('spec/support/config.yml')

      def default_config = db_config[db.to_s]
    end
  end
end
