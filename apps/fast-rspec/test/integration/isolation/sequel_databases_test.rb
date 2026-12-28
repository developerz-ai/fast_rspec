# frozen_string_literal: true

require_relative 'helper'

# rubocop:disable-next Metrics/AbcSize, Metrics/MethodLength -- a test here is a scenario told from start to end
class SequelDatabasesTest < Minitest::Test
  include IsolationHelper

  def sequel(url, name) = "#{url}/#{name}"

  def create(url, *names)
    require 'sequel'
    Sequel.connect(sequel(url, 'postgres'), keep_reference: false) do |admin|
      existing = admin[:pg_database].select_map(:datname)
      names.each do |name|
        existing.grep(/\A#{name}(_run\d+)?([-_]\d+)?\z/)
                .each { |old| admin.run("DROP DATABASE #{admin.literal(old.to_sym)}") }
        admin.run("CREATE DATABASE #{name}")
        Sequel.connect(sequel(url, name), keep_reference: false) { |db| db.create_table(:rows) { Integer :worker } }
      end
    end
  end

  # One given as options, one by a block, and with the options frozen, as many applications leave them.
  def test_every_shard_has_a_clone
    url = server('FAST_RSPEC_TEST_POSTGRES_URL')
    results, left = in_project do
      create(url, 'frs_shard_test', 'frs_shard_b_test', 'frs_shard_c_test')
      db = Sequel.connect(sequel(url, 'frs_shard_test'), servers: { b: { database: 'frs_shard_b_test' },
                                                                    c: ->(_db) { { database: 'frs_shard_c_test' } } })
      db.freeze
      shards = %i[default b c]
      results = run_workers(workers: 2) do
        shards.map do |shard|
          db[:rows].server(shard).insert(worker: FastRspec::Runner.worker_id)
          [db.fetch('SELECT current_database() AS name').server(shard).first[:name],
           db[:rows].server(shard).select_map(:worker)]
        end
      end
      [results, shards.map { |shard| db[:rows].server(shard).count }]
    end

    templates = %w[frs_shard_test frs_shard_b_test frs_shard_c_test]

    results.each do |id, shards|
      clones = templates.map { |name| FastRspec::Isolation::Databases.clone_name(name, id) }

      assert_equal(clones.map { |name| [name, [id]] }, shards)
    end
    assert_equal([0, 0, 0], left)
  end

  # A row is a hash for Sequel, which loses columns that have no name of their own. So it did not learn what to empty.
  def test_what_one_run_leaves_is_gone_in_the_next
    url = server('FAST_RSPEC_TEST_POSTGRES_URL')
    runs = in_project do
      create(url, 'frs_left_test')
      db = Sequel.connect(sequel(url, 'frs_left_test'))
      db.create_table(:pets) { primary_key :id }
      Array.new(3) do
        run_workers(workers: 2) do
          left = db[:pets].count
          [db.fetch('SELECT oid FROM pg_database WHERE datname = current_database()').get, left, db[:pets].insert]
        end
      end
    end

    assert_equal 1, runs.uniq.size, "not the same clones: #{runs}"
    assert_equal([[0, 1]] * 2, runs.first.values.map { |_, *found| found })
  end

  def test_what_one_run_leaves_is_gone_in_the_next_on_mysql
    url = server('FAST_RSPEC_TEST_MYSQL_URL').sub('mysql:', 'trilogy:')
    runs = in_project do
      require 'sequel'
      Sequel.connect(sequel(url, 'mysql'), keep_reference: false) do |admin|
        ['DROP DATABASE IF EXISTS frs_left_test', 'CREATE DATABASE frs_left_test'].each { |sql| admin.run(sql) }
      end
      db = Sequel.connect(sequel(url, 'frs_left_test'))
      db.create_table(:pets) { primary_key :id }
      Array.new(3) { run_workers(workers: 2) { [db[:pets].count, db[:pets].insert] } }
    end

    assert_equal([[0, 1]], runs.flat_map(&:values).uniq)
  end

  # The parent asks the server at the socket whether it is the one that Sequel is connected to.
  def test_a_url_with_a_socket_leads_to_the_clone
    url = server('FAST_RSPEC_TEST_POSTGRES_URL')
    uri = URI.parse(url)
    results = in_project do
      create(url, 'frs_pipe_test')
      pass_on(".s.PGSQL.#{uri.port}", uri.host, uri.port)
      ENV['BY_SOCKET'] = "postgres://#{uri.userinfo}@#{URI.encode_uri_component(Dir.pwd)}:#{uri.port}/frs_pipe_test"
      db = Sequel.connect(sequel(url, 'frs_pipe_test'))
      run_workers(workers: 2) { [db.opts[:database], File.basename(ENV.fetch('BY_SOCKET'))] }
    end
    clones = Array.new(2) { |id| FastRspec::Isolation::Databases.clone_name('frs_pipe_test', id) }

    assert_equal(clones.each_with_index.to_h { |name, id| [id, [name, name]] }, results)
  end

  # Both have a connection to it, by names that they give the adapter themselves.
  def test_active_record_and_sequel_share_the_clone_of_a_database
    config = postgres('frs_shared_test')
    results = in_project do
      create_database(config)
      define_users
      require 'sequel'
      db = Sequel.connect(sequel(server('FAST_RSPEC_TEST_POSTGRES_URL'), 'frs_shared_test'))
      run_workers(workers: 2) do
        User.create!(name: FastRspec::Runner.worker_id.to_s)
        db[:users].select_map(:name)
      end
    end

    assert_equal({ 0 => %w[0], 1 => %w[1] }, results)
  end

  # sequel-activerecord_connection: the database has a name for Active Record only.
  def test_sequel_on_the_connection_of_active_record
    config = postgres('frs_borrowed_test')
    results = in_project do
      create_database(config)
      define_users
      require 'sequel'
      db = Sequel.postgres(extensions: :activerecord_connection)
      run_workers(workers: 2) do
        User.create!(name: FastRspec::Runner.worker_id.to_s)
        db[:users].select_map(:name)
      end
    end

    assert_equal({ 0 => %w[0], 1 => %w[1] }, results)
  end
end
