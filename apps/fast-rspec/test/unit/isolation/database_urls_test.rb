# frozen_string_literal: true

require 'fast_rspec/isolation'

# What subprocesses and connections made by hand read. Expected is what Active Record 8.1 makes of a
# URL, which it completes from database.yml.
class DatabaseUrlsTest < Minitest::Test
  POSTGRES = ['postgresql', nil, nil, nil, 'app_test'].freeze

  def lead(url, *keys, variable: 'DATABASE_URL', &same)
    same ||= ->(*) { flunk('nothing has to be asked') }
    FastRspec::Isolation::Databases::Urls.lead(variable, url, keys.to_h { |key| [key, "#{key.last}_0"] }, &same)
  end

  # A host and a port are those of the configuration, or what is usual, wherever they are not given.
  def test_urls_that_lead_to_the_database
    here = POSTGRES.dup.tap { |key| key[1] = 'localhost' }
    odd = POSTGRES.dup.tap { |key| key[1, 2] = ['db', 5433] }

    { ['postgres://u:p@localhost:5432/app_test?pool=4', here] => 'postgres://u:p@localhost:5432/app_test_0?pool=4',
      ['postgresql://127.0.0.1:5432/app_test', here] => 'postgresql://127.0.0.1:5432/app_test_0',
      ['postgres://[::1]/app_test', here] => 'postgres://[::1]/app_test_0',
      ['postgres://db/app_test', odd] => 'postgres://db/app_test_0',
      ['postgres:///app_test', odd] => 'postgres:///app_test_0',
      ['postgis://localhost/app%5Ftest', here] => 'postgis://localhost/app_test_0' }
      .each { |(url, key), expected| assert_equal expected, lead(url, key), url }
  end

  # One machine may have a server on a socket and another on TCP, or two on sockets. Without a host it is a socket.
  def test_a_url_with_another_address_on_this_machine
    here, there = %w[localhost /run/postgresql].map { |host| POSTGRES.dup.tap { |key| key[1] = host } }

    { ['postgres://u@localhost/app_test', POSTGRES] => 'postgres://u@localhost/app_test_0',
      ['postgres:///app_test?host=/var/run/postgresql', here] => 'postgres:///app_test_0?host=/var/run/postgresql',
      ['postgres://%2Fvar%2Frun%2Fpostgresql/app_test', there] => 'postgres://%2Fvar%2Frun%2Fpostgresql/app_test_0',
      ['postgres://127.0.0.1/app_test', there] => 'postgres://127.0.0.1/app_test_0' }.each do |(url, key), expected|
      asked = nil

      assert_equal(expected, lead(url, key) { |*address| asked = address })
      assert_equal(['DATABASE_URL', url, key], asked)
      assert_nil(lead(url, key) { false })
    end
  end

  # libpq takes the last one it is given, and what a URL has after the `?` comes after its path.
  def test_a_database_that_is_named_among_the_options
    here = POSTGRES.dup.tap { |key| key[1] = 'localhost' }

    assert_equal 'postgresql://localhost/app_test_0?dbname=app_test_0&sslmode=disable',
                 lead('postgresql://localhost/app_test?dbname=app_test&sslmode=disable', here)
    assert_equal 'postgresql://localhost/app_test_0?dbname=app_test_0',
                 lead('postgresql://localhost?dbname=app_test', here)
    assert_nil lead('postgresql://localhost/app_test?dbname=other', here)
  end

  def test_mysql_and_its_socket
    key = ['trilogy', nil, nil, '/tmp/mysql.sock', 'app test']

    assert_equal 'mysql2://u@localhost/app%20test_0?socket=/tmp/mysql.sock',
                 lead('mysql2://u@localhost/app%20test?socket=/tmp/mysql.sock', key)
    assert_nil(lead('mysql2://u@localhost/app%20test?socket=/tmp/other.sock', key) { false })
  end

  def test_sqlite_files_by_any_path
    key = ['sqlite3', nil, nil, nil, 'db/test.sqlite3']

    assert_equal 'sqlite3:db/test.sqlite3_0?timeout=5', lead('sqlite3:db/test.sqlite3?timeout=5', key)
    assert_equal "sqlite3:#{Dir.pwd}/db/test.sqlite3_0", lead("sqlite3:#{Dir.pwd}/db/test.sqlite3", key)
    assert_equal 'sqlite://db/test.sqlite3_0', lead('sqlite://db/test.sqlite3', key)
  end

  def test_a_database_in_memory_is_the_subprocesss_own
    assert_nil lead('sqlite3::memory:', ['sqlite3', nil, nil, nil, ':memory:'])
  end

  def test_a_url_without_a_name_takes_it_from_the_configuration
    assert_equal 'postgres://localhost/app_test_0?pool=2', lead('postgres://localhost/?pool=2', POSTGRES) { true }
    assert_nil(lead('postgres://localhost', POSTGRES, variable: 'STATISTICS') { true })
    assert_nil(lead('postgres://localhost', POSTGRES, POSTGRES.dup.tap { |key| key[4] = 'queue_test' }) { true })
  end

  def lead_libpq(to:, host: nil, port: nil, database: nil, &same)
    same ||= ->(*) { flunk('nothing has to be asked') }
    FastRspec::Isolation::Databases::Urls.lead_libpq({ 'PGHOST' => host, 'PGPORT' => port, 'PGDATABASE' => database },
                                                     { ['postgresql', *to] => 'app_test_0' }, &same)
  end

  def test_the_variables_of_libpq_with_a_socket
    given = { host: '/run/my pg', port: '5433', database: 'app_test', to: ['localhost', 5433, nil, 'app_test'] }
    asked = nil

    assert_equal('app_test_0', lead_libpq(**given) { |*address| asked = address })
    assert_equal(['PGHOST', 'postgresql://%2Frun%2Fmy%20pg:5433/app_test', ['postgresql', *given[:to]]], asked)
    assert_nil(lead_libpq(**given) { false })
  end

  # Those missing are the same for everybody who leaves them out, database.yml included.
  def test_the_variables_of_libpq
    [[{ host: 'db', port: '5433' }, ['db', 5433, nil, 'app_test']],
     [{ host: 'db', port: '5433' }, [nil, nil, nil, 'app_test']],
     [{}, ['127.0.0.1', nil, nil, 'app_test']],
     [{}, ['db', 5433, nil, nil]]].each do |variables, key|
      assert_equal 'app_test_0', lead_libpq(database: 'app_test', to: key, **variables), key.inspect
    end
  end

  def test_the_variables_of_libpq_may_mean_another_database
    [[{ database: 'app_test' }, ['db', nil, nil, 'app_test']],
     [{ database: 'app_test' }, ['localhost', 5433, nil, 'app_test']],
     [{ database: 'app' }, [nil, nil, nil, 'app_test']],
     [{ host: 'db' }, ['db', nil, nil, 'app_test']]].each do |variables, key|
      assert_nil lead_libpq(to: key, **variables), key.inspect
    end
  end

  def test_urls_of_other_databases_stay
    ['postgres://localhost:5433/app_test', 'postgres://example.com/app_test', 'postgres://localhost/app_test2',
     'mysql2://localhost/app_test', 'https://localhost/app_test', "postgres://localhost/app_test%\xFF"].each do |url|
      assert_nil lead(url, POSTGRES), url.inspect
    end
  end
end
