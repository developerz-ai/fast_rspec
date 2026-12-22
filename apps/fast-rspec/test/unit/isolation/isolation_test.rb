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

  def test_storage_fallback_reads_shared_blob_but_deletes_only_worker_copy
    Dir.mktmpdir do |dir|
      shared = File.join(dir, 'shared')
      worker = File.join(shared, 'w0')
      FileUtils.mkdir_p(worker)
      File.write(File.join(shared, 'blob'), 'shared')
      service = StorageDisk.new(worker)
      service.extend(Isolation::Storage::Fallback)
      service.fast_rspec_root = shared

      assert_equal('shared', service.download('blob'))
      service.delete('blob')

      assert_equal('shared', File.read(File.join(shared, 'blob')))
    end
  end

  StorageDisk = Struct.new(:root) do
    def path_for(key) = File.join(root, key)
    def download(key) = File.read(path_for(key))
    def delete(key) = FileUtils.rm_f(path_for(key))
  end

  def test_run_lock_denial_never_falls_back_to_first_slot
    runs = Isolation::Databases::Runs
    runs.stub(:directory, -> { raise Errno::EROFS, 'read only' }) do
      errors = Array.new(2) { assert_raises(Isolation::Error) { runs.number(['readonly-lock-test']) } }

      assert(errors.all? { |error| error.message.include?('cannot acquire database isolation lock') })
    end
  end

  def test_clones_do_not_reprovision_while_a_release_is_in_progress
    clones = Isolation::Databases::Clones.new
    key = ['test']
    started = Queue.new
    proceed = Queue.new
    engine = CloneReleaseProbe.new(started, proceed)
    clones.instance_variable_get(:@engines)[key] = engine
    clones.provision(key, 1)
    releasing = Thread.new { clones.release(1) }
    started.pop
    provisioned = Thread.new { clones.provision(key, 1) }
    Thread.pass
    proceed << true
    releasing.value

    assert_equal 'clone', provisioned.value
    assert_equal 'clone', clones.instance_variable_get(:@provisioned)[[key, 1]]
  end

  CloneReleaseProbe = Struct.new(:started, :proceed) do
    def provision(_id) = 'clone'

    def release(_name)
      started << true
      proceed.pop
    end
  end

  def test_redis_invalid_database_input_is_rejected_without_changing_state
    session = Isolation::Redis::Session.new(0)
    share = Object.new
    share.define_singleton_method(:slot) { |number| number.nil? ? nil : Isolation::Redis::Share::Slot.new(number, nil) }

    assert_raises(Isolation::Error) { session.translate(%w[SELECT invalid], share) }
    assert_equal 0, session.database
  end

  def test_run_lock_file_closes_if_flock_raises
    runs = Isolation::Databases::Runs
    file = Object.new
    file.define_singleton_method(:flock) { |_| raise Errno::EIO }
    file.define_singleton_method(:close) { @closed = true }
    file.define_singleton_method(:closed?) { !!@closed }

    File.stub(:new, file) do
      assert_raises(Errno::EIO) { runs.send(:take, 'unused') }
    end
    assert_predicate file, :closed?
  end

  def test_two_threads_share_one_run_lock_for_the_same_database
    runs = Isolation::Databases::Runs
    calls = 0
    acquire = lambda do |_path|
      calls += 1
      Thread.pass
      [calls, Object.new]
    end
    results = nil
    runs.stub(:take, acquire) do
      runs.stub(:directory, 'tmp') do
        results = Array.new(2) { Thread.new { runs.number(['concurrent-lock-test']) } }.map(&:value)
      end
    end

    assert_equal [1, 1], results
    assert_equal 1, calls
  end

  def test_run_lock_failure_is_not_treated_as_an_available_slot
    runs = Isolation::Databases::Runs

    runs.stub(:directory, -> { raise Errno::EACCES }) do
      assert_raises(Isolation::Error) { runs.number(['lock-failure-test']) }
    end
  end

  def test_sqlite_release_does_not_delete_a_preexisting_named_database
    Dir.mktmpdir do |dir|
      template = File.join(dir, 'template.sqlite3')
      existing = File.join(dir, 'existing.sqlite3')
      File.write(template, 'template')
      File.write(existing, 'other data')
      session = Object.new.tap { |stub| stub.define_singleton_method(:rows) { |_sql| [] } }
      connector = Object.new.tap { |stub| stub.define_singleton_method(:current) { |&block| block.call(session) } }
      engine = SQLite.new(connector, template)
      engine.prepare
      engine.ensure_named(existing)
      engine.release(existing)

      assert_equal 'other data', File.read(existing)
    end
  end
end

class SQLiteOwnershipTest < Minitest::Test
  SQLite = FastRspec::Isolation::Databases::SQLite

  def test_sqlite_failed_main_copy_leaves_no_partial_database
    Dir.mktmpdir do |dir|
      template = File.join(dir, 'template.sqlite3')
      target = File.join(dir, 'named.sqlite3')
      File.write(template, 'template')
      session = Object.new.tap { |stub| stub.define_singleton_method(:rows) { |_sql| [] } }
      connector = Object.new.tap { |stub| stub.define_singleton_method(:current) { |&block| block.call(session) } }
      engine = SQLite.new(connector, template)
      engine.prepare

      IO.stub(:copy_stream, ->(*) { raise IOError, 'copy failed' }) do
        assert_raises(IOError) { engine.ensure_named(target) }
      end
      assert_path_exists target
    end
  end

  def test_failed_copy_does_not_delete_a_replacement_main_file
    Dir.mktmpdir do |dir|
      template = File.join(dir, 'template.sqlite3')
      target = File.join(dir, 'named.sqlite3')
      File.write(template, 'template')
      engine = sqlite_engine(template)
      engine.prepare
      copy = lambda do |*|
        File.unlink(target)
        File.write(target, 'external')
        raise IOError, 'copy failed'
      end

      IO.stub(:copy_stream, copy) { assert_raises(IOError) { engine.ensure_named(target) } }
      assert_equal 'external', File.read(target)
    end
  end

  def test_release_preserves_a_main_file_replaced_after_copy
    Dir.mktmpdir do |dir|
      template = File.join(dir, 'template.sqlite3')
      target = File.join(dir, 'named.sqlite3')
      File.write(template, 'template')
      engine = sqlite_engine(template)
      engine.prepare
      engine.ensure_named(target)
      File.unlink(target)
      File.write(target, 'external')
      engine.release(target)

      assert_equal 'external', File.read(target)
    end
  end

  def test_release_preserves_a_wal_replaced_after_copy
    Dir.mktmpdir do |dir|
      template = File.join(dir, 'template.sqlite3')
      target = File.join(dir, 'named.sqlite3')
      File.write(template, 'template')
      File.write("#{template}-wal", 'wal')
      engine = sqlite_engine(template)
      engine.prepare
      engine.ensure_named(target)
      File.unlink("#{target}-wal")
      File.write("#{target}-wal", 'external')
      engine.release(target)

      assert_equal 'external', File.read("#{target}-wal")
    end
  end

  def test_release_preserves_side_files_created_after_the_database
    Dir.mktmpdir do |dir|
      template = File.join(dir, 'template.sqlite3')
      target = File.join(dir, 'named.sqlite3')
      File.write(template, 'template')
      engine = sqlite_engine(template)
      engine.prepare
      engine.ensure_named(target)
      File.write("#{target}-journal", 'external')
      engine.release(target)

      assert_equal 'external', File.read("#{target}-journal")
    end
  end

  def test_release_preserves_preexisting_side_files
    Dir.mktmpdir do |dir|
      template = File.join(dir, 'template.sqlite3')
      target = File.join(dir, 'named.sqlite3')
      File.write(template, 'template')
      File.write("#{target}-journal", 'unrelated')
      engine = sqlite_engine(template)
      engine.prepare

      assert_raises(Errno::EEXIST) { engine.ensure_named(target) }
      engine.release(target)

      assert_equal 'unrelated', File.read("#{target}-journal")
    end
  end

  def test_failed_repeat_creation_preserves_the_first_owned_database
    Dir.mktmpdir do |dir|
      template = File.join(dir, 'template.sqlite3')
      target = File.join(dir, 'named.sqlite3')
      File.write(template, 'template')
      engine = sqlite_engine(template)
      engine.prepare
      engine.send(:copy, target)

      assert_raises(Errno::EEXIST) { engine.send(:copy, target) }
      assert_equal 'template', File.read(target)
    end
  end

  def test_sqlite_failed_wal_copy_leaves_no_partial_files
    Dir.mktmpdir do |dir|
      template = File.join(dir, 'template.sqlite3')
      target = File.join(dir, 'named.sqlite3')
      File.write(template, 'template')
      File.write("#{template}-wal", 'wal')
      engine = sqlite_engine(template)
      engine.prepare
      original = IO.method(:copy_stream)
      copy = lambda do |source, file|
        source.path.end_with?('-wal') ? raise(IOError, 'wal failed') : original.call(source, file)
      end

      IO.stub(:copy_stream, copy) { assert_raises(IOError) { engine.ensure_named(target) } }
      assert_equal [true, true], [File.exist?(target), File.exist?("#{target}-wal")]
    end
  end

  def test_sqlite_does_not_replace_an_existing_wal_at_a_named_target
    Dir.mktmpdir do |dir|
      template = File.join(dir, 'template.sqlite3')
      target = File.join(dir, 'named.sqlite3')
      File.write(template, 'template')
      File.write("#{template}-wal", 'source wal')
      File.write("#{target}-wal", 'unrelated wal')
      session = Object.new.tap { |stub| stub.define_singleton_method(:rows) { |_sql| [] } }
      connector = Object.new.tap { |stub| stub.define_singleton_method(:current) { |&block| block.call(session) } }
      engine = SQLite.new(connector, template)
      engine.prepare

      assert_raises(Errno::EEXIST) { engine.ensure_named(target) }
      engine.release(target)

      assert_equal('unrelated wal', File.read("#{target}-wal"))
    end
  end

  private

  def sqlite_engine(template)
    session = Object.new.tap { |stub| stub.define_singleton_method(:rows) { |_sql| [] } }
    connector = Object.new.tap { |stub| stub.define_singleton_method(:current) { |&block| block.call(session) } }
    SQLite.new(connector, template)
  end
end

class IsolationTest
  def test_server_provision_does_not_drop_a_database_created_after_prepare
    session = MysqlSession.new('0', ['app_test'])
    engine = Isolation::Databases::Mysql.new(session, 'app_test', 2)
    engine.prepare
    session.databases << 'app_test_run2_0'
    def session.execute(sql)
      executed << sql
      raise 'database exists' if sql.start_with?('CREATE DATABASE')
    end

    assert_raises(RuntimeError) { engine.provision(0) }
    assert_empty(session.executed.grep(/DROP|TRUNCATE/))
  end

  def test_existing_server_database_is_not_assumed_to_be_a_clone
    session = MysqlSession.new('0', %w[app_test app_test_run2_0])
    engine = Isolation::Databases::Mysql.new(session, 'app_test', 2)
    engine.prepare

    assert_raises(Isolation::Error) { engine.provision(0) }
    assert_empty(session.executed.grep(/DROP|TRUNCATE/))
  end

  def test_sqlite_does_not_overwrite_an_existing_derived_path
    Dir.mktmpdir do |dir|
      template = File.join(dir, 'app_test.sqlite3')
      unrelated = "#{template}_run2_0"
      File.write(template, 'template')
      File.write(unrelated, 'unrelated')
      session = Object.new.tap { |stub| stub.define_singleton_method(:rows) { |_sql| [] } }
      connector = Object.new.tap { |stub| stub.define_singleton_method(:current) { |&block| block.call(session) } }
      engine = SQLite.new(connector, template, 2)
      engine.prepare
      name = engine.provision(0)

      assert_equal('unrelated', File.read(unrelated))
      assert_equal('template', File.read(SQLite.path(name)))
      engine.release(name)

      assert_equal('unrelated', File.read(unrelated))
    end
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
    %w[1 0].each do |setting|
      session = MysqlSession.new(setting, ['app_test'])
      engine = Isolation::Databases::Mysql.new(session, 'app_test')
      engine.prepare
      engine.ensure_named('APP_TEST')

      assert_empty(session.executed.grep(/DROP/))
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
  def test_a_clone_listed_in_another_case_is_not_assumed_owned
    session = MysqlSession.new('2', %w[App_Test App_Test_0])
    engine = Isolation::Databases::Mysql.new(session, 'App_Test')
    engine.prepare

    assert_raises(Isolation::Error) { engine.provision(0) }
    assert_empty(session.executed.grep(/DROP/))
  end

  def test_failed_pipeline_cannot_send_further_commands_on_an_uncertain_session
    session = Isolation::Redis::Session.new(0)
    share = Object.new
    share.define_singleton_method(:slot) { |number| Isolation::Redis::Share::Slot.new(number, nil) }
    transport = Class.new do
      def call_pipelined(*) = raise('pipeline failed')
    end
    middleware = Class.new(transport) { prepend Isolation::Redis::Middleware }.new
    middleware.instance_variable_set(:@fast_rspec_session, session)
    middleware.instance_variable_set(:@fast_rspec_share, share)

    Isolation.stub(:threads?, false) do
      assert_raises(RuntimeError) { middleware.call_pipelined([%w[SELECT 1], %w[GET a]], nil) }
    end
    assert_raises(Isolation::Error) { session.translate(%w[FLUSHDB], share) }
  end

  def test_transport_error_invalidates_uncertain_single_command_session
    session = Isolation::Redis::Session.new(0)
    share = Object.new
    share.define_singleton_method(:slot) { |number| Isolation::Redis::Share::Slot.new(number, nil) }
    transport = Class.new do
      def call(*) = raise(IOError, 'connection lost')
    end
    middleware = Class.new(transport) { prepend Isolation::Redis::Middleware }.new
    middleware.instance_variable_set(:@fast_rspec_session, session)
    middleware.instance_variable_set(:@fast_rspec_share, share)

    Isolation.stub(:threads?, false) do
      assert_raises(IOError) { middleware.call(%w[SELECT 1], nil) }
    end
    assert_raises(Isolation::Error) { session.translate(%w[FLUSHDB], share) }
  end

  def test_middleware_restores_database_when_select_raises
    session = Isolation::Redis::Session.new(0)
    share = Object.new
    share.define_singleton_method(:slot) { |number| Isolation::Redis::Share::Slot.new(number, nil) }
    transport = Class.new do
      def call(*) = raise('ERR rejected')
    end
    middleware = Class.new(transport) { prepend Isolation::Redis::Middleware }.new
    middleware.instance_variable_set(:@fast_rspec_session, session)
    middleware.instance_variable_set(:@fast_rspec_share, share)

    Isolation.stub(:threads?, false) do
      assert_raises(RuntimeError) { middleware.call(%w[SELECT 1], nil) }
    end
    assert_equal 0, session.database
  end

  def test_transaction_rejects_select_until_exec_reply_arrives
    session = Isolation::Redis::Session.new(0)
    share = Object.new
    share.define_singleton_method(:slot) { |number| Isolation::Redis::Share::Slot.new(number, nil) }
    sent = session.translate(%w[MULTI], share)
    session.receive(sent, 'OK')
    sent = session.translate(%w[EXEC], share)
    session.receive(sent, [])
    select = %w[SELECT 1]
    session.translate(select, share)

    assert_equal '1', select.last
  end

  def test_redis_select_is_rejected_inside_a_transaction
    session = Isolation::Redis::Session.new(0)
    share = Object.new
    share.define_singleton_method(:slot) { |number| Isolation::Redis::Share::Slot.new(number, nil) }
    sent = session.translate(%w[MULTI], share)
    session.receive(sent, 'OK')

    assert_raises(Isolation::Error) { session.translate(%w[SELECT 1], share) }
    assert_equal 0, session.database
  end

  def test_failed_redis_select_does_not_change_the_active_database
    session = Isolation::Redis::Session.new(0)
    share = Object.new
    share.define_singleton_method(:slot) { |number| Isolation::Redis::Share::Slot.new(number, nil) }
    sent = session.translate(%w[SELECT 1], share)
    session.receive(sent, RuntimeError.new('ERR rejected'))

    assert_equal 0, session.database
  end

  def test_redis_rejects_unmapped_select_before_a_shared_flush
    session = Isolation::Redis::Session.new(0)
    slot = Isolation::Redis::Share::Slot.new(15, Isolation::Redis::Namespace.new('safe:', nil))
    share = Object.new
    share.define_singleton_method(:slot) { |number| number.zero? ? slot : nil }

    assert_raises(Isolation::Error) { session.translate(%w[SELECT 1], share) }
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

      assert_match(%r{\Afile:.*/app_test\.sqlite3_0\?mode=rw\z}, name)
      assert_equal(%w[rows rows], [File.read(template), File.read(SQLite.path(name))])
    end
  end

  def test_redis_key_positions_follow_the_servers_description
    spec = Isolation::Redis::KeyPositions::Spec

    found = { get: [spec.new(1, 1, 1), 2], mset: [spec.new(1, -1, 2), 5], blpop: [spec.new(1, -2, 1), 4],
              ping: [spec.new(0, 0, 0), 1] }.transform_values { |rule, size| rule.positions(size) }

    assert_equal({ get: [1], mset: [1, 3], blpop: [1, 2], ping: [] }, found)
  end
end
