# frozen_string_literal: true

require 'erb'
require 'yaml'
require_relative 'helper'

# A program that a test starts reads DATABASE_URL, which leads to the worker's database, and database.yml, which may
# add the number of the worker to it.
class DatabaseYmlTest < Minitest::Test
  include IsolationHelper

  ADDED = '{ test: { url: "<%= [ENV["DATABASE_URL"], ENV["TEST_ENV_NUMBER"]].join %>" } }'
  BESIDE = '{ test: { url: "<%= ENV["DATABASE_URL"] %>", pool: 5<%= ENV["TEST_ENV_NUMBER"] %> } }'

  SCHEMES = { postgres: 'postgres', mysql: 'trilogy', sqlite: nil }.freeze

  SCHEMES.each_key do |engine|
    define_method(:"test_the_number_is_added_to_the_url_#{engine}") do
      assert_equal([['test', 'test', ''], ['test2', 'test2', ''], ['test3', 'test3', '']], seen(engine, ADDED))
    end

    # The names are not those of the file then.
    define_method(:"test_the_number_is_added_to_the_url_where_rails_names_the_databases_#{engine}") do
      expected = names.zip(['', '?application_name=', '?application_name=']).map { |name, rest| [name, name, rest] }

      assert_equal(expected, seen(engine, ADDED, schema_only: true))
    end

    define_method(:"test_the_number_is_somewhere_else_#{engine}") do
      assert_equal(names.map { |name| [name, name, ''] }, seen(engine, BESIDE))
    end
  end

  # Active Record makes the directory when it connects, so each process of parallel_tests has one.
  def test_the_number_is_that_of_a_directory
    results = in_project do
      load_active_record
      FileUtils.mkdir_p('config')
      File.write('config/database.yml',
                 '{ test: { adapter: sqlite3, database: "db/test<%= ENV["TEST_ENV_NUMBER"] %>/primary.sqlite3" } }')
      connect_by_database_yml
      run_workers { User.create! && [ActiveRecord::Base.connection_db_config.database, User.count] }
    end

    assert_equal(['', 2, 3].map { |number| ["db/test#{number}/primary.sqlite3", 1] }, results.sort.map(&:last))
  end

  def names = Array.new(WORKERS) { |id| "test#{separator}#{id}" }

  # Of each worker, without what they have in common: its database, the one that a program of its tests finds, and what
  # the variable has after that.
  def seen(engine, file, schema_only: false)
    config = public_send(engine, "frs_added_#{engine}_test") if SCHEMES[engine]
    results = in_project do
      ENV['DATABASE_URL'] = config ? url_of(config, SCHEMES[engine]) : 'sqlite3:frs_added_sqlite_test'
      FileUtils.mkdir_p('config')
      File.write('config/database.yml', file)
      config ? create_database(config) : load_active_record
      connect_by_database_yml
      require 'active_record/test_databases' if schema_only
      FastRspec::Isolation::Databases.schema_only = schema_only
      run_workers { seen_here }
    end
    results.sort.map { |_, found| found.map { |text| text.delete_prefix("frs_added_#{engine}_") } }
  end

  def seen_here
    program = ActiveRecord::DatabaseConfigurations.new(database_yml).configs_for(env_name: 'test').first
    databases = [ActiveRecord::Base.connection_db_config, program].map { |config| File.basename(config.database) }
    [*databases, ENV.fetch('DATABASE_URL')[/\?.*/].to_s]
  end

  def connect_by_database_yml
    ActiveRecord::Base.configurations = database_yml
    ActiveRecord::Base.establish_connection(:test)
    define_users
  end

  def database_yml = YAML.safe_load(ERB.new(File.read('config/database.yml')).result)

  def url_of(config, scheme)
    user, password, host, port, name = config.values_at(*%w[username password host port database])
    "#{scheme}://#{user}:#{password}@#{host}:#{port}/#{name}"
  end
end
