# frozen_string_literal: true

require 'tmpdir'
require 'fast_rspec/isolation'

class IsolationTest < Minitest::Test
  Isolation = FastRspec::Isolation
  SQLite = Isolation::Databases::SQLite

  # A connector and its session in one, for a server whose databases are empty.
  MysqlSession = Struct.new(:lower_case_table_names, :databases) do
    def executed = @executed ||= []
    def session(_database) = yield(self)
    def execute(sql) = executed << sql
    def quote(value) = "'#{value}'"
    def quote_name(name) = "`#{name}`"

    def rows(sql)
      case sql
      when /@@lower_case_table_names/ then [[lower_case_table_names]]
      when /default_character_set_name/ then [%w[utf8mb4 utf8mb4_bin]]
      when /\ASELECT schema_name FROM/ then databases.each_slice(1).to_a
      else []
      end
    end
  end

  def test_slots_leave_serial_runs_alone
    assert_equal([9887, 'files'], [Isolation.port(9887, nil), Isolation.name('files', nil)])
    assert_equal([9889, 'files_2'], [Isolation.port(9887, 2), Isolation.name('files', 2)])
  end

  def test_tmp_dir_is_created_per_worker
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        path = Isolation.tmp_dir('uploads', worker: 1)

        assert_equal([true, 'tmp/fast_rspec/w1/uploads'], [File.directory?(path), path.delete_prefix("#{Dir.pwd}/")])
      end
    end
  end

  def test_sqlite_recognises_databases_without_a_file
    names = [nil, '', ':memory:', 'file::memory:?cache=shared', 'storage/test.sqlite3']

    assert_equal(['storage/test.sqlite3'], names.reject { |name| SQLite.memory?(name) })
    assert_equal('/data/app_test.sqlite3', SQLite.path('file:/data/app_test.sqlite3?mode=rw'))
  end

  # A server cuts an overlong name short, into the template's or another clone's: such a name
  # is refused before anything is dropped. PostgreSQL counts bytes, MySQL characters.
  def test_a_name_the_server_would_cut_short_is_refused
    databases = Isolation::Databases
    accents = 'é' * 31
    refused = [
      -> { databases::Postgresql.new(nil, "#{accents}x").provision(0) },
      -> { databases::Postgresql.new(nil, "#{accents}x").ensure_named("#{accents}x2") },
      -> { databases::Mysql.new(nil, 'x' * 63).provision(0) }
    ]

    refused.each { |attempt| assert_raises(Isolation::Error, &attempt) }
    # MySQL counts characters: these fit whole, so they stay two names.
    names = %w[a b].map { |letter| databases.clone_name("#{accents}#{letter}", 0) }

    assert_equal(names, names.map { |name| databases::Mysql.new(nil, name).send(:fitting, name) })
  end

  # On Windows and macOS `APP_TEST` is the template `app_test`: creating it anew would drop that.
  def test_a_name_that_differs_from_the_templates_in_case_is_the_template_where_mysql_says_so
    { '1' => [], '0' => ['DROP DATABASE IF EXISTS `APP_TEST`'] }.each do |setting, dropped|
      session = MysqlSession.new(setting, ['app_test'])
      engine = Isolation::Databases::Mysql.new(session, 'app_test')
      engine.prepare
      engine.ensure_named('APP_TEST')

      assert_equal(dropped, session.executed.grep(/DROP/))
    end
  end

  def test_a_user_who_may_not_create_databases_is_told_what_to_do
    session = MysqlSession.new('0', ['app_test'])
    def session.execute(_sql) = raise("Access denied for user 'app'@'%' to database 'app_test_0'")
    engine = Isolation::Databases::Mysql.new(session, 'app_test')
    engine.prepare
    error = assert_raises(Isolation::Error) { engine.provision(0) }

    assert_match(/may not create app_test_0.*Access denied.*FAST_RSPEC_WORKERS=1/m, error.message)
  end

  # macOS (2) keeps the case a database was created with, and finds it by any.
  def test_a_clone_listed_in_another_case_is_used_again
    session = MysqlSession.new('2', %w[App_Test App_Test_0])
    engine = Isolation::Databases::Mysql.new(session, 'App_Test')
    engine.prepare

    assert_equal('app_test_0', engine.provision(0))
    assert_empty(session.executed.grep(/DROP/))
  end

  def test_redis_replies_after_a_discarded_transaction_are_read_as_usual
    session = Isolation::Redis::Session.new(0)
    namespace = Isolation::Redis::Namespace.new('p:', nil)
    names = %w[MULTI KEYS DISCARD KEYS BLPOP]
    replies = ['OK', 'QUEUED', 'OK', ['p:a'], ['p:list', 'p:value']]
    read = names.zip(replies).map do |name, reply|
      session.receive(Isolation::Redis::Session::Sent.new(name, namespace), reply)
    end

    assert_equal(['OK', 'QUEUED', 'OK', ['a'], ['list', 'p:value']], read)
  end

  def test_a_sqlite_uri_keeps_its_query_after_the_worker_suffix
    Dir.mktmpdir do |dir|
      template = File.join(dir, 'app_test.sqlite3')
      File.write(template, 'rows')
      session = Object.new.tap { |stub| stub.define_singleton_method(:rows) { |_sql| [] } }
      connector = Object.new.tap { |stub| stub.define_singleton_method(:current) { |&block| block.call(session) } }
      engine = SQLite.new(connector, "file:#{template}?mode=rw")
      engine.prepare
      name = engine.provision(0)

      assert_equal(["file:#{template}#{name[/[-_]0/]}?mode=rw", 'rows', 'rows'],
                   [name, File.read(template), File.read(SQLite.path(name))])
    end
  end

  def test_redis_key_positions_follow_the_servers_description
    spec = Isolation::Redis::KeyPositions::Spec

    found = { get: [spec.new(1, 1, 1), 2], mset: [spec.new(1, -1, 2), 5], blpop: [spec.new(1, -2, 1), 4],
              ping: [spec.new(0, 0, 0), 1] }.transform_values { |rule, size| rule.positions(size) }

    assert_equal({ get: [1], mset: [1, 3], blpop: [1, 2], ping: [] }, found)
  end
end
