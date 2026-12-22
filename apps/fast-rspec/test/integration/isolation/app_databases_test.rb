# frozen_string_literal: true

require_relative 'helper'

# What apps do with their databases beyond having one.
# rubocop:disable-next Metrics/AbcSize, Metrics/MethodLength -- a test here is a scenario told from start to end
class AppDatabasesTest < Minitest::Test
  include IsolationHelper

  # Rails 8 gives cache, queue and cable databases of their own, here on three kinds of servers.
  # The replica's user may only read, whichever of the two comes first.
  %w[writing reading].each do |first|
    define_method(:"test_several_databases_#{first}_first") do
      configs = { 'primary' => postgres('frs_primary_test'), 'queue' => postgres('frs_queue_test'),
                  'cache' => mysql('frs_cache_test'),
                  'cable' => { 'adapter' => 'sqlite3', 'database' => 'cable_test.sqlite3' } }
      results = in_project do
        configs.each_value { |config| create_rows_table(config) }
        replica = configs['primary'].merge('username' => create_reader(configs['primary']), 'replica' => true)
        replicated = { 'primary_replica' => replica, **configs }
        ActiveRecord::Base.configurations = { 'test' => first == 'reading' ? replicated : configs.merge(replicated) }
        models = define_models(configs.keys, first)
        run_workers(work: ->(_) { models.each { |model| model.create!(name: own_name) } && sleep(0.02) }) do
          reader = ActiveRecord::Base.connected_to(role: :reading) do
            [models.first.connection.select_value('SELECT current_user'), models.first.distinct.pluck(:name)]
          end
          [models.map { |model| model.distinct.pluck(:name) }, reader]
        end
      end

      results.each { |id, found| assert_equal([[[id.to_s]] * 4, ['frs_reader', [id.to_s]]], found) }
    end
  end

  def own_name = FastRspec::Runner.worker_id.to_s

  def create_rows_table(config)
    if config['adapter'] == 'sqlite3'
      ActiveRecord::Base.establish_connection(config)
    else
      create_database(config)
    end
    ActiveRecord::Schema.define(version: 1) { create_table(:rows) { |t| t.string :name } }
    ActiveRecord::Base.remove_connection
  end

  def create_reader(config)
    ActiveRecord::Base.establish_connection(config)
    connection = ActiveRecord::Base.connection
    unless connection.select_value("SELECT 1 FROM pg_roles WHERE rolname = 'frs_reader'")
      connection.execute("CREATE ROLE frs_reader LOGIN PASSWORD '#{config['password']}'")
    end
    connection.execute('GRANT SELECT ON ALL TABLES IN SCHEMA public TO frs_reader')
    ActiveRecord::Base.remove_connection
    'frs_reader'
  end

  def define_models(names, first)
    names.map do |name|
      roles = { writing: name.to_sym }
      roles[:reading] = :primary_replica if name == 'primary'
      roles = roles.sort_by { |role, _| role.to_s == first ? 0 : 1 }.to_h
      record = Class.new(ActiveRecord::Base) { self.abstract_class = true }
      Object.const_set(:"#{name.capitalize}Record", record)
      record.primary_abstract_class if name == 'primary'
      record.connects_to(database: roles)
      Object.const_set(:"#{name.capitalize}Row", Class.new(record) { self.table_name = 'rows' })
    end
  end

  def test_shards
    results = in_project do
      load_active_record
      files = %w[one two].to_h { |name| [name, { 'adapter' => 'sqlite3', 'database' => "#{name}_test.sqlite3" }] }
      files.each_value { |config| create_rows_table(config) }
      ActiveRecord::Base.configurations = { 'test' => { **files, 'replica' => files['two'].merge('replica' => true) } }
      record = Object.const_set(:ShardRecord, Class.new(ActiveRecord::Base) { self.abstract_class = true })
      record.connects_to(shards: { default: { writing: :one, reading: :one },
                                   two: { writing: :two, reading: :replica } })
      row = Object.const_set(:Row, Class.new(record))
      each_shard = lambda { |role, &block|
        %i[default two].map do |shard|
          record.connected_to(shard: shard, role: role, &block)
        end
      }
      run_workers(work: ->(_) { each_shard.call(:writing) { row.create!(name: own_name) } && sleep(0.02) }) do
        each_shard.call(:reading) { row.distinct.pluck(:name) }
      end
    end

    results.each { |id, shards| assert_equal([[id.to_s]] * 2, shards) }
  end

  # CREATE DATABASE ... TEMPLATE copies what is in the database. These settings are not.
  def test_postgresql_types_extensions_schemas_and_settings
    config = postgres('frs_features_test')
    results = in_project do
      create_database(config)
      connection = ActiveRecord::Base.connection
      ['CREATE EXTENSION hstore', "CREATE TYPE mood AS ENUM ('good', 'bad')", 'CREATE SCHEMA tenant',
       "CREATE TABLE tenant.things (id serial, mood mood DEFAULT 'good', tags hstore)",
       "ALTER DATABASE frs_features_test SET timezone TO 'Asia/Tokyo'",
       'ALTER DATABASE frs_features_test SET search_path TO tenant, public'].each { |sql| connection.execute(sql) }
      run_workers do
        raw = connect_by_hand(ActiveRecord::Base.connection_db_config.configuration_hash)
        raw.exec("INSERT INTO things (tags) VALUES ('a=>1')")
        ["SELECT mood || (tags->'a') FROM things", 'SHOW timezone', 'SHOW search_path'].map do |sql|
          raw.exec(sql).getvalue(0, 0)
        end
      end
    end

    assert_equal([['good1', 'Asia/Tokyo', 'tenant, public']], results.values.uniq)
  end

  def connect_by_hand(hash)
    require 'pg'
    PG.connect(host: hash[:host], port: hash[:port], user: hash[:username], password: hash[:password],
               dbname: hash[:database])
  end

  # Read by subprocesses, and by tests that connect without Active Record.
  def test_urls_in_the_environment_lead_to_the_clone
    url = server('FAST_RSPEC_TEST_POSTGRES_URL')
    results, rows = in_project do
      create_database(postgres('frs_url_test'))
      define_users
      ENV['DATABASE_URL'] = "#{url}/frs_url_test?pool=4"
      ENV['LEGACY_URL'] = 'postgres://127.0.0.1:1/frs_url_test'
      require 'pg'
      results = run_workers do
        User.create!
        raw = PG.connect(ENV.fetch('DATABASE_URL').delete_suffix('?pool=4'))
        [raw.exec('SELECT COUNT(*) FROM users').getvalue(0, 0), ENV.fetch('LEGACY_URL')]
      end
      [results, User.count]
    end

    assert_equal([['1', 'postgres://127.0.0.1:1/frs_url_test']], results.values.uniq)
    assert_equal(0, rows)
  end

  %w[postgres mysql sqlite].each do |engine|
    define_method(:"test_a_run_that_rails_would_divide_#{engine}") { assert_schema_only(engine) }
    define_method(:"test_two_runs_at_once_#{engine}") { assert_apart(engine) }
  end

  # Rails' workers load the schema, into databases that it names. What somebody left in the test
  # database stays there, and is seen by no test.
  def assert_schema_only(engine)
    config = engine == 'sqlite' ? { 'adapter' => 'sqlite3' } : public_send(engine, 'unused')
    name = "frs_divided_#{engine}_test"
    runs, left = in_project do
      load_active_record
      create_rows_table(config.merge('database' => name))
      FileUtils.mkdir_p('config')
      yaml = { 'test' => config.merge('database' => 'NAME') }.to_yaml
      File.write('config/database.yml', yaml.sub('NAME', "#{name}<%= ENV['TEST_ENV_NUMBER'] %>"))
      ActiveRecord::Base.configurations = { 'test' => config.merge('database' => name) }
      ActiveRecord::Base.establish_connection(:test)
      row = Object.const_set(:Row, Class.new(ActiveRecord::Base))
      row.create!(name: 'left behind')
      require 'active_record/test_databases'
      FastRspec::Isolation::Databases.schema_only = true
      runs = Array.new(2) do
        run_workers { [File.basename(ActiveRecord::Base.connection_db_config.database), row.count, row.create!.id] }
      end
      [runs, row.pluck(:name)]
    end
    require 'active_record/version'
    expected = Array.new(WORKERS) { |id| [id, ["#{name}#{separator}#{id}", 0, 1]] }.to_h

    assert_equal([expected, expected], runs)
    assert_equal(['left behind'], left)
  end

  # In two terminals, say. One would empty the clones of the other, or drop them.
  def assert_apart(engine)
    config = public_send(engine, "frs_twice_#{engine}_test") unless engine == 'sqlite'
    counts = in_project do
      if config
        create_database(config)
      else
        load_active_record
        ActiveRecord::Base.establish_connection(adapter: 'sqlite3', database: 'twice_test.sqlite3')
      end
      define_users
      ActiveRecord::Base.connection_handler.clear_all_connections!(:all)
      runs = Array.new(2) { |run| fork { count_own_users(run) } }
      runs.each { |pid| Process.wait(pid) }
      Array.new(2) { |run| File.read("run#{run}") }
    end

    assert_equal(['{"0" => 24}', '{"1" => 24}'], counts)
  end

  # The second run starts while the first is at work. Each of them must see its own rows, and all of them.
  def count_own_users(run)
    sleep(0.01) until run.zero? || File.exist?('begun')
    work = lambda do |_|
      FileUtils.touch('begun')
      User.create!(name: run.to_s) && sleep(0.1)
    end
    counts = run_workers(units: 24, work: work) { User.group(:name).count }
    File.write("run#{run}", counts.values.reduce { |all, own| all.merge(own) { |_, one, other| one + other } }.inspect)
  rescue StandardError => e
    File.write("run#{run}", e.message)
  ensure
    exit!(0) # past the exit handlers of the test
  end
end
