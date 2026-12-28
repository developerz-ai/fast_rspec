# frozen_string_literal: true

require 'digest'
require 'English'
require 'rbconfig'
require_relative 'clones_helper'

# Whose a database is that goes by the name of a clone.
# rubocop:disable-next Metrics/AbcSize, Metrics/ClassLength, Metrics/MethodLength -- a test here is a scenario told from start to end
class MarksTest < Minitest::Test
  include ClonesHelper

  def config = ActiveRecord::Base.connection_db_config.configuration_hash.stringify_keys

  def clones(name, run: nil) = Array.new(2) { |id| [id, clone_name(name, id, run: run)] }.to_h

  def names = run_workers(workers: 2) { current_database }

  # Yields a connection to the server that no clone is in the way of.
  def on_server(config)
    Object.const_set(:Server, Class.new(ActiveRecord::Base)) unless defined?(Server)
    Server.establish_connection(config.merge('database' => config['adapter'] == 'postgresql' ? 'postgres' : nil))
    yield Server.connection
  ensure
    Server.remove_connection
  end

  # In the place of whatever has the name, by means that fast_rspec knows nothing of, and with a row.
  def somebody_makes(config, name)
    if config['adapter'] == 'sqlite3'
      FileUtils.rm_f(name)
      SQLite3::Database.new(name) { |database| database.execute('CREATE TABLE orders (name)') }
      SQLite3::Database.new(name) { |database| database.execute("INSERT INTO orders VALUES ('precious')") }
    else
      on_server(config) do |connection|
        connection.execute("DROP DATABASE #{connection.quote_column_name(name)}")
        connection.execute("CREATE DATABASE #{connection.quote_column_name(name)}")
      end
      connect_other(config, name)
      create_orders(Other.connection)
      Other.remove_connection
    end
  end

  # What loading a dump of a clone leaves, `pg_dump -C` or `mysqldump --databases --routines`: the
  # database is another one, and has the same mark. A file is copied.
  def restore(config, name)
    if config['adapter'] == 'sqlite3'
      FileUtils.cp(name, 'dump')
      FileUtils.rm(name)
      FileUtils.cp('dump', name)
      SQLite3::Database.new(name) { |database| database.execute('CREATE TABLE orders (name)') }
      return SQLite3::Database.new(name) { |database| database.execute("INSERT INTO orders VALUES ('precious')") }
    end

    mark = on_server(config) { |connection| mark_of(connection, name) }
    somebody_makes(config, name)
    on_server(config) { |connection| connection.execute(mark) }
  end

  # As the SQL that makes it.
  def mark_of(connection, name)
    if connection.adapter_name == 'PostgreSQL'
      comment = connection.select_value("SELECT shobj_description(oid, 'pg_database') FROM pg_database " \
                                        "WHERE datname = #{connection.quote(name)}")
      "COMMENT ON DATABASE #{connection.quote_column_name(name)} IS #{connection.quote(comment)}"
    else
      procedure = "#{connection.quote_column_name(name)}.`fast_rspec_copy`"
      connection.select_rows("SHOW CREATE PROCEDURE #{procedure}").first[2].sub('`fast_rspec_copy`', procedure)
    end
  end

  ENGINES.each do |engine|
    define_method(:"test_a_#{engine}_clone_that_somebody_has_restored_from_a_dump_is_theirs") do
      runs, rows, template = in_project do
        template(engine, "frs_dumped_#{engine}_test")
        database = config
        killed_run # SQLite's clones do not outlive another
        restore(database, clone_name(database['database'], 1))
        [Array.new(2) { names }, rows_of(database, clone_name(database['database'], 1)), database['database']]
      end

      assert_equal(['precious'], rows)
      assert_equal([clones(template, run: 2)] * 2, runs)
    end

    # Rails' own `parallelize` in another checkout does it, or a person.
    define_method(:"test_a_#{engine}_database_that_somebody_makes_while_the_tests_run_is_theirs") do
      runs, rows, template = in_project do
        template(engine, "frs_meanwhile_#{engine}_test")
        database = config
        first = run_workers(workers: 2) do
          name = current_database
          ActiveRecord::Base.connection_handler.clear_all_connections!(:all)
          somebody_makes(database, name) if FastRspec::Runner.worker_id == 1
          name
        end
        [[first, names, names], rows_of(database, clone_name(database['database'], 1)), database['database']]
      end

      assert_equal(['precious'], rows)
      assert_equal([clones(template), *[clones(template, run: 2)] * 2], runs)
    end

    # What `db:test:prepare` does. The clone is the test's to replace, and stays ours.
    define_method(:"test_a_#{engine}_clone_that_a_test_makes_again_is_still_a_clone") do
      runs, template, left = in_project do
        template(engine, "frs_again_#{engine}_test")
        runs = Array.new(2) do
          run_workers(workers: 2) do
            name = current_database
            ActiveRecord::Base.connection_handler.clear_all_connections!(:all)
            FastRspec::Runner.worker_id.zero? ? make_again : make_again_in_a_subprocess
            name
          end
        end
        [runs, config['database'], Dir["#{config['database']}[-_]*"]]
      end

      assert_equal([clones(template)] * 2, runs)
      assert_empty(left)
    end
  end

  def make_again
    ActiveRecord::Tasks::DatabaseTasks.root = Dir.pwd
    ActiveRecord::Tasks::DatabaseTasks.purge(ActiveRecord::Base.connection_db_config)
  end

  # One that has fast_rspec in it, as an app has by its Gemfile. There the Railtie calls `resume`.
  def make_again_in_a_subprocess
    File.write('again.rb', <<~RUBY)
      require 'fast_rspec/base'
      require 'active_record'
      FastRspec::Isolation::Databases::Remade.resume
      ActiveRecord::Base.configurations = { 'test' => #{config.inspect} }
      ActiveRecord::Base.establish_connection(:test)
      ActiveRecord::Tasks::DatabaseTasks.root = Dir.pwd
      ActiveRecord::Tasks::DatabaseTasks.purge(ActiveRecord::Base.connection_db_config)
    RUBY
    library = $LOAD_PATH.grep(%r{fast-rspec/lib}).flat_map { |path| ['-I', path] }
    system({ 'RAILS_ENV' => 'test' }, RbConfig.ruby, *library, 'again.rb') || raise('the subprocess has failed')
  end

  # Names, and what tells that it is the same database and none made anew by that name.
  def clones_of_a_run
    ActiveRecord::Base.connection_handler.clear_all_connections!(:all)
    Process.wait(fork do
      seen = run_workers(workers: 2) { [current_database, identity_of_database, User.count, User.create!.id] }
      File.write('seen', Marshal.dump(seen))
      exit!(0)
    end)
    Marshal.load(File.binread('seen')) # rubocop:disable Security/MarshalLoad -- our own child
  end

  def identity_of_database
    case User.connection.adapter_name
    when 'PostgreSQL'
      User.connection.select_value('SELECT oid FROM pg_database WHERE datname = current_database()')
    when 'SQLite' then File.stat(config['database']).ino
    else # of a table that is not written to, as letting ids start over counts as well
      User.connection.select_value('SELECT create_time FROM information_schema.tables ' \
                                   "WHERE table_schema = database() AND table_name = 'ar_internal_metadata'").to_s
    end
  end

  # What a server says of itself is not the same after a restart; its databases are.
  module Restarted
    def server_id(session) = File.exist?('restarted') ? [*super, 'restarted'] : super
  end

  SERVERS.each do |server|
    define_method(:"test_every_run_uses_the_#{server}_clones_of_the_first") do
      runs = in_project do
        template(server, "frs_reused_#{server}_test")
        engine = FastRspec::Isolation::Databases.engine_for(config['adapter'])
        engine.singleton_class.prepend(Restarted)
        runs = Array.new(3) { clones_of_a_run }
        FileUtils.touch('restarted')
        [*runs, clones_of_a_run]
      end

      assert_equal(clones("frs_reused_#{server}_test"), runs.first.transform_values(&:first))
      assert_equal([runs.first] * 4, runs)
      assert_equal([[0, 1]], runs.first.values.map { |seen| seen.last(2) }.uniq)
    end
  end

  # Those with a name of ours are deleted after each run, and made by that name again. One with a name of the
  # user's stays.
  def test_every_run_uses_the_sqlite_clones_of_the_first
    ours, named = in_project do
      template('sqlite', 'frs_reused_test')
      ours = Array.new(3) { [clones_of_a_run.transform_values(&:first), Dir['frs_reused_test.sqlite3?*']] }
      name_by_worker(config, 'frs_reused_test')
      [ours, Array.new(3) { clones_of_a_run[1].first(2) }]
    end

    assert_equal([[clones('frs_reused_test.sqlite3'), []]] * 3, ours)
    assert_equal('frs_reused_test2.sqlite3', named.first.first)
    assert_equal(1, named.uniq.size)
  end

  # The names would be lost for good, one set with every run.
  def test_a_database_that_is_made_by_somebody_else_is_mentioned_at_the_end
    _out, err = capture_subprocess_io do
      in_project do
        template('postgres', 'frs_lost_test')
        database = config
        ActiveRecord::Base.connection_handler.clear_all_connections!(:all)
        pid = fork do
          run_workers(workers: 2) do
            name = current_database
            ActiveRecord::Base.connection_handler.clear_all_connections!(:all)
            somebody_makes(database, name) if FastRspec::Runner.worker_id == 1
          end
          exit
        end
        Process.wait(pid)
      end
    end

    said = err.lines.grep(/frs_lost_test/)

    assert_equal(1, said.size, err)
    assert_match(/#{clone_name('frs_lost_test', 1)} had been a worker's copy.*the next run takes other/, said.first)
  end

  # A copy for a worker that did not exist yet, made of another worker's by hand.
  def test_a_copy_of_a_named_sqlite_clone_is_theirs
    message, rows, used = in_project do
      template('sqlite', 'frs_third_test')
      name_by_worker(config, 'frs_third_test')
      run_workers(workers: 2)
      FileUtils.cp('frs_third_test2.sqlite3', 'frs_third_test3.sqlite3')
      with_other_database(config, 'frs_third_test3.sqlite3') { |connection| create_orders(connection) }
      used = run_workers(workers: 3) { current_database }
      ActiveRecord::Base.connection.add_column(:users, :email, :string)
      [refusal { run_workers(workers: 3) }, rows_of(config, 'frs_third_test3.sqlite3'), used[2]]
    end

    assert_equal(['precious'], rows)
    assert_equal('frs_third_test3.sqlite3', used)
    assert_match(/frs_third_test3.sqlite3, .* is not up to date.*fast_rspec did not make it/m, message)
  end

  # Its place for the mark is taken, and the id is the app's to keep. Any other place is in the way of somebody: a
  # table shows in the schema, the rest of the header has to be zero, and a second file can get lost.
  def test_a_named_copy_of_a_sqlite_database_with_an_id_of_its_own_has_to_be_deleted_when_it_is_outdated
    ids, message, renewed = in_project do
      template('sqlite', 'frs_own_test')
      ActiveRecord::Base.connection.execute('PRAGMA application_id = 42')
      name_by_worker(config, 'frs_own_test')
      ids = Array.new(2) { run_workers(workers: 2) { User.connection.select_value('PRAGMA application_id') } }
      ActiveRecord::Base.connection.add_column(:users, :email, :string)
      message = refusal { run_workers(workers: 2) }
      File.delete('frs_own_test2.sqlite3')
      [ids, message, run_workers(workers: 2) { User.connection.column_exists?(:users, :email) }]
    end

    assert_equal([{ 0 => 42, 1 => 42 }] * 2, ids)
    assert_match(/frs_own_test2.sqlite3, .* is not up to date.*test.sqlite3 has an application_id .*Delete/m, message)
    assert_equal({ 0 => true, 1 => true }, renewed)
  end

  # `kill -9`, or the memory of the machine is full. Such a database would be in the way for good.
  SERVERS.each do |server|
    define_method(:"test_a_#{server}_run_that_ends_while_it_makes_clones_leaves_none_without_a_mark") do
      runs, left = in_project do
        template(server, "frs_early_#{server}_test")
        unmarked = -> { existing(ActiveRecord::Base.connection).grep(/frs_early_#{server}_test_run|_unfinished_/) }
        before = unmarked.call # other tests stop a run as well
        engine = FastRspec::Isolation::Databases.engine_for(server == 'mysql' ? 'trilogy' : server)
        engine.singleton_class.prepend(EndEarly)
        refusal { run_workers(workers: 2) }
        FileUtils.touch('ended')
        [Array.new(2) { names }, unmarked.call - before]
      end

      assert_equal([clones("frs_early_#{server}_test")] * 2, runs)
      assert_empty(left)
    end
  end

  # The name that every run had for its unfinished copy once, and now that of another run on another machine.
  def test_an_unfinished_postgresql_database_that_nobody_knows_of_is_left_alone
    rows, runs = in_project do
      template('postgres', 'frs_making_test')
      names = [0, 1].map do |id|
        of = [ActiveRecord::Base.connection.select_value('SELECT current_user'), 'frs_making_test',
              clone_name('frs_making_test', id)]
        "fast_rspec_unfinished_#{Digest::SHA256.hexdigest(of.inspect)[0, 24]}"
      end
      with_other_database(config, names.first) { |connection| create_orders(connection) }
      database = config
      runs = Array.new(2) { self.names }
      rows = rows_of(database, names.first)
      on_server(database) { |connection| connection.execute("DROP DATABASE #{names.first}") }
      [rows, runs]
    end

    assert_equal(['precious'], rows)
    assert_equal([clones('frs_making_test')] * 2, runs)
  end

  # As empty as one of ours before it has its mark, and no run has said that it was about to make it.
  def test_an_empty_mysql_database_is_left_alone
    runs, left = in_project do
      template('mysql', 'frs_blank_test')
      connection = ActiveRecord::Base.connection
      blank = clone_name('frs_blank_test', 1)
      connection.execute("CREATE DATABASE `#{blank}` CHARACTER SET armscii8 COLLATE armscii8_bin")
      [Array.new(2) { names }, connection.select_value(<<~SQL)]
        SELECT default_collation_name FROM information_schema.schemata WHERE schema_name = '#{blank}'
      SQL
    end

    assert_equal([clones('frs_blank_test', run: 2)] * 2, runs)
    assert_equal('armscii8_bin', left)
  end

  # Killed with its workers while they make their clones, and not by the process that runs next.
  ENGINES.each do |engine|
    define_method(:"test_what_a_killed_#{engine}_run_has_left_unfinished_is_cleared_up") do
      killed, runs, left = in_project do
        template(engine, "frs_killed_#{engine}_test")
        there = lambda do
          next Dir['frs_killed*'] if engine == 'sqlite'

          existing(ActiveRecord::Base.connection).grep(/frs_killed_#{engine}_test.|_unfinished_/)
        end
        before = there.call
        killed_while_making(engine)
        killed = there.call - before
        [killed.size, Array.new(2) { names }, there.call - before]
      end
      name = "frs_killed_#{engine}_test#{'.sqlite3' if engine == 'sqlite'}"

      assert_operator(killed, :>, 0)
      assert_equal([clones(name)] * 2, runs)
      assert_empty(left - clones(name).values)
    end
  end

  # The server has refused to make it, or was never asked. Were it looked for ever after, that would take every later
  # run a connection.
  def test_a_postgresql_copy_that_will_never_come_is_forgotten
    noted = in_project do
      template('postgres', 'frs_never_test')
      User.create! # which a schema file could not
      place = File.expand_path('locks')
      Etc.define_singleton_method(:systmpdir) { place }
      in_somebody_elses_session { refusal { run_workers(workers: 2) } }
      refused = unfinished_notes
      File.write(Dir['locks/*/*.1'].first, "+\"fast_rspec_unfinished_#{'0' * 24}\"\n", mode: 'a')
      before = unfinished_notes
      run_workers(workers: 2)
      [refused, before.size, unfinished_notes]
    end

    assert_equal([[], 1, []], noted)
  end

  # Made by hand and kept: neither Active Record's pools nor the block that ran it close it. One to another database
  # may hold a lock, which would be gone.
  def test_a_postgresql_connection_that_belongs_to_no_pool_is_in_nobodys_way
    runs, locks = in_project do
      template('postgres', 'frs_loose_test')
      User.create! # which a schema file could not
      parameters = config.transform_keys(&:to_sym)
      kept, locking = [{}, { database: 'postgres' }].map do |other|
        ActiveRecord::Base.connection.class.new(parameters.merge(other)).tap { |adapter| adapter.select_value('SELECT 1') }
      end
      locking.execute('SELECT pg_advisory_lock(41)')
      runs = run_workers(workers: 2) { [kept.select_value('SELECT current_database()'), current_database, User.count] }
      [runs, locking.select_value("SELECT COUNT(*) FROM pg_locks WHERE locktype = 'advisory' AND " \
                                  'pid = pg_backend_pid()')]
    end

    assert_equal(clones('frs_loose_test').transform_values { |name| [name, name, 1] }, runs)
    assert_equal(1, locks)
  end

  def in_somebody_elses_session
    connect_other(config, config['database'])
    Other.connection.select_value('SELECT 1')
    yield
  ensure
    Other.remove_connection
  end

  def unfinished_notes
    noted, done = Dir['locks/*/*'].flat_map { |file| File.readlines(file) }.partition { |line| line.start_with?('+') }
    noted.map { |line| line.delete_prefix('+') } - done.map { |line| line.delete_prefix('-') }
  end

  def killed_while_making(engine)
    databases = FastRspec::Isolation::Databases
    maker = databases.engine_for({ 'mysql' => 'trilogy' }.fetch(engine, engine)).singleton_class
    in_killed_group do
      step = engine == 'sqlite' ? :mark : :sign
      maker.prepend(Module.new { define_method(step) { |*| Process.kill('KILL', -Process.getpgrp) && sleep } })
      run_workers(workers: 2)
    end
  end

  # An old clone is on its way out then, to a directory of ours, in it, and seen to be ours.
  { 'File.rename' => 0, 'File.binread' => 1, 'FileUtils.rm_rf' => 1 }.each do |step, moved|
    define_method(:"test_what_a_run_killed_at_#{step}_while_it_deletes_a_sqlite_clone_has_left_is_cleared_up") do
      killed, left = in_project do
        template('sqlite', 'frs_deleting_test')
        killed_while_deleting(step)
        killed = Dir['frs_deleting_test.sqlite3?*/'].map { |directory| Dir.children(directory).size }
        run_workers(workers: 2)
        [killed, Dir['frs_deleting_test.sqlite3?*']]
      end

      assert_equal([moved], killed)
      assert_empty(left)
    end
  end

  # It has come there after we had looked at the name, which is a bit like that of the directory.
  def test_what_a_killed_run_has_moved_and_is_somebody_elses_is_kept
    said, rows, files = in_project do
      template('sqlite', 'frs_moved.fast_rspec_test')
      database = config
      with_other_database(database, 'theirs') { |connection| create_orders(connection) }
      killed_while_deleting('File.binread') do |clone|
        FileUtils.cp('theirs', clone)
        %w[-wal -journal].each { |suffix| File.write("#{clone}#{suffix}", 'theirs') }
      end
      moved = Dir['frs_moved.fast_rspec_test.sqlite3?*/*'].min
      _out, said = capture_subprocess_io { run_workers(workers: 2) }
      files = Dir["#{moved}*"].to_h { |file| [file.delete_prefix(moved), File.size(file)] }
      [said, rows_of(database, moved), files]
    end

    assert_match(/a run that was killed has moved frs_moved.fast_rspec_test.sqlite3.0 to .*it stays there/, said)
    assert_equal(['precious'], rows)
    assert_equal({ '-journal' => 6, '-wal' => 6 }, files.except(''))
  end

  # The run ends as the first worker does this to its clone. The block gets to see that right before.
  def killed_while_deleting(step)
    owner, name = step.split('.')
    killer = Module.new { define_method(name) { |*, **| Process.kill('KILL', -Process.getpgrp) && sleep } }
    in_killed_group do
      FastRspec::Isolation::Databases::SQLite.prepend(Module.new do
        define_method(:release) { |id| FastRspec::Runner.worker_id == 1 ? sleep : super(id) }
        define_method(:own_directory) do |file|
          super(file).tap do
            next unless FastRspec::Runner.worker_id.zero? && File.exist?(file)

            yield file if block_given?
            Object.const_get(owner).singleton_class.prepend(killer)
          end
        end
      end)
      run_workers(workers: 2)
    end
  end

  # The session ends when the server has made the database, and before it can say so.
  { 'postgres' => 'SELECT pg_terminate_backend(%d)', 'mysql' => 'KILL %d' }.each do |engine, kill|
    define_method(:"test_a_#{engine}_copy_that_is_made_while_the_connection_breaks_is_cleared_up") do
      broken, left = in_project do
        template(engine, "frs_broken_#{engine}_test")
        there = -> { existing(ActiveRecord::Base.connection).grep(/frs_broken_#{engine}_test.|_unfinished_/) }
        before = there.call
        break_after_create(kill)
        broken = refusal { run_workers(workers: 2) }
        run_workers(workers: 2)
        [broken, there.call - before - clones("frs_broken_#{engine}_test").values]
      end

      assert_match(/failed to start/, broken)
      assert_empty(left)
    end
  end

  def break_after_create(kill)
    session = FastRspec::Isolation::Databases::ActiveRecordStore::Connector::Session
    config = self.config
    on_server = method(:on_server)
    session.prepend(Module.new do
      define_method(:execute) do |sql|
        return super(sql) if !sql.start_with?('CREATE DATABASE') || File.exist?('broken')

        FileUtils.touch('broken')
        id = rows("SELECT #{kill.start_with?('KILL') ? 'CONNECTION_ID()' : 'pg_backend_pid()'} AS id").first.first
        super(sql)
        on_server.call(config) { |connection| connection.execute(format(kill, id)) }
        super('SELECT 1')
      end
    end)
  end

  # A file by the name that unfinished copies once had.
  def test_sqlite_files_beside_a_clone_that_are_somebody_elses
    rows, runs, stray = in_project do
      template('sqlite', 'frs_beside_test')
      theirs = "#{clone_name('frs_beside_test.sqlite3', 0)}.fast_rspec"
      log = "#{clone_name('frs_beside_test.sqlite3', 1)}-wal"
      with_other_database(config, theirs) { |connection| create_orders(connection) }
      first = names
      File.write(log, 'the log of a database that has been moved away')
      runs = [first, names]
      [rows_of(config, theirs), runs, File.read(log)]
    end

    assert_equal(['precious'], rows)
    assert_equal([clones('frs_beside_test.sqlite3'), clones('frs_beside_test.sqlite3', run: 2)], runs)
    assert_equal('the log of a database that has been moved away', stray)
  end

  # Right before the old copy goes, or right after. A file system without links is one of those that come with
  # virtual machines. There one moment remains: see the next test.
  [true, false].product(%w[before after]).each do |links, moment|
    define_method(:"test_a_sqlite_database_made_#{moment}_we_remove_ours_is_kept_with#{'out' unless links}_links") do
      message, rows = in_project do
        template('sqlite', 'frs_meanwhile_test')
        File.define_singleton_method(:link) { |*| raise Errno::EPERM } unless links
        database = config
        name = clone_name('frs_meanwhile_test.sqlite3', 1)
        meanwhile = Module.new do
          define_method(:remove) do |file|
            FileUtils.cp('theirs', name) if file.end_with?(name) && moment == 'before'
            super(file)
            FileUtils.cp('theirs', name) if file.end_with?(name) && moment == 'after'
          end
        end
        with_other_database(database, 'theirs') { |connection| create_orders(connection) }
        FastRspec::Isolation::Databases::SQLite.prepend(meanwhile)
        [refusal { run_workers(workers: 2) }, rows_of(database, name)]
      end

      assert_match(/frs_meanwhile_test.sqlite3.1 (?:was made by something else just now|is there, and is not)/, message)
      assert_equal(['precious'], rows)
    end
  end

  # This is lost: what is written to the new file while it is still empty, for a tenth of a millisecond and only where
  # there are no links. No call replaces a file on the condition that it is empty. Who has written there hears of it
  # from SQLite with the next change.
  def test_a_sqlite_database_made_in_the_empty_file_is_lost_without_links
    orders, heard = in_project do
      template('sqlite', 'frs_moment_test')
      File.define_singleton_method(:link) { |*| raise Errno::EPERM }
      name = File.expand_path(clone_name('frs_moment_test.sqlite3', 1))
      File.singleton_class.prepend(Module.new do
        define_method(:rename) do |from, to|
          next super(from, to) unless to == name && File.empty?(name)

          theirs = SQLite3::Database.new(name)
          theirs.execute_batch("CREATE TABLE orders (name); INSERT INTO orders VALUES ('precious')")
          super(from, to)
          File.write('heard', begin
            theirs.execute("INSERT INTO orders VALUES ('next')")
          rescue SQLite3::Exception => e
            e.message
          end)
        end
      end)
      [run_workers(workers: 2) { User.connection.table_exists?(:orders) }, File.read('heard')]
    end

    assert_equal({ 0 => false, 1 => false }, orders)
    assert_match(/readonly database/, heard)
  end

  # Right after our file has gone, and before its log would have, if it had one.
  def test_a_sqlite_database_that_is_made_while_we_remove_ours_keeps_its_log
    message, files = in_project do
      template('sqlite', 'frs_log_test')
      killed_run
      name = clone_name('frs_log_test.sqlite3', 1)
      theirs = [name, "#{name}-wal"]
      File.singleton_class.prepend(Module.new do
        define_method(:rename) do |from, to|
          super(from, to).tap do
            theirs.each { |file| File.write(file, 'theirs') } if from.end_with?(name)
          end
        end
      end)
      message = refusal { run_workers(workers: 2) }
      [message, theirs.map { |file| File.read(file) if File.exist?(file) }]
    end

    assert_match(/frs_log_test.sqlite3.1 was made by something else just now/, message)
    assert_equal(%w[theirs theirs], files)
  end

  # What a connection to a clone leaves that has been deleted: a job of the last run, or a console. Were it taken
  # for somebody's, this run and all later ones would need other names. Whoever has it open hears of it from SQLite.
  def test_an_empty_sqlite_file_does_not_stand_in_the_way
    before, after, error = in_project do
      template('sqlite', 'frs_empty_test')
      before = names
      open = SQLite3::Database.new(before.fetch(1))
      open.execute('SELECT 1 FROM sqlite_master')
      raise 'there is no empty file' unless File.empty?(before.fetch(1))

      after = names
      [before, after, refusal { open.execute('CREATE TABLE late (id int)') }]
    end

    assert_equal(before, after)
    refute_nil(error)
  end

  # By the name that a killed run has recorded, and with the rights of the same user.
  def test_a_postgresql_database_that_somebody_has_restored_under_a_recorded_name_is_kept
    rows = in_project do
      template('postgres', 'frs_recorded_test')
      database = config
      unfinished = -> { on_server(database) { |connection| existing(connection).grep(/_unfinished_/) } }
      before = unfinished.call
      killed_while_making('postgres')
      name = (unfinished.call - before).first
      with_other_database(database, name) { |connection| create_orders(connection) }
      names
      rows_of(database, name).tap do
        on_server(database) { |connection| connection.execute("DROP DATABASE #{name}") }
      end
    end

    assert_equal(['precious'], rows)
  end

  # Nobody has it, but nothing is to depend on that.
  %w[postgres sqlite].each do |engine|
    define_method(:"test_what_has_the_random_name_of_an_unfinished_#{engine}_copy_is_kept") do
      message, rows = in_project do
        template(engine, "frs_random_#{engine}_test")
        taken = 'f' * 16
        first = [taken] # in each worker
        random = SecureRandom.method(:hex)
        SecureRandom.define_singleton_method(:hex) { |*bytes| first.shift || random.call(*bytes) }
        file = "#{clone_name('frs_random_sqlite_test.sqlite3', 1)}.fast_rspec_#{taken}"
        name = engine == 'sqlite' ? file : "fast_rspec_unfinished_#{taken}"
        database = config
        with_other_database(database, name) { |connection| create_orders(connection) }
        message = refusal { run_workers(workers: 2) }
        rows = rows_of(database, name)
        on_server(database) { |connection| connection.execute("DROP DATABASE #{name}") } if engine == 'postgres'
        [message, rows]
      end

      assert_match(/_f+" already exists|File exists/, message)
      assert_equal(['precious'], rows)
    end
  end

  # Another run may be using them, which nothing would tell.
  ENGINES.each do |engine|
    define_method(:"test_named_#{engine}_databases_are_made_but_not_renewed_without_a_place_for_a_lock") do
      first, message = in_project do
        name = "frs_unlocked_#{engine}_test"
        template(engine, name)
        name_by_worker(config, name)
        File.write('no_directory', '')
        place = File.expand_path('no_directory')
        Etc.define_singleton_method(:systmpdir) { place }
        first = names
        ActiveRecord::Base.connection.execute("INSERT INTO schema_migrations (version) VALUES ('2')")
        [first, refusal { run_workers(workers: 2) }]
      end

      assert_match(/_test2/, first[1])
      assert_match(/_test2.* is not up to date.*Nothing tells whether another run is using it/m, message)
    end
  end

  # A database is there, and its mark is not.
  module EndEarly
    def sign(...) = File.exist?('ended') ? super : exit!(1)
  end

  # Starts so many runs at once, for none of which the system has a place for temporary files, and returns
  # what their workers had and the messages. A process for each, which ends as a run does.
  def runs_without_a_place_for_a_lock(count)
    File.write('no_directory', '')
    place = File.expand_path('no_directory')
    ActiveRecord::Base.connection_handler.clear_all_connections!(:all)
    runs = Array.new(count) do |run|
      fork do
        Etc.define_singleton_method(:systmpdir) { place }
        $stderr.reopen("said#{run}")
        srand(1) # `--seed 1` for both
        work = lambda do |_|
          User.create!
          FileUtils.touch("begun#{run}_#{FastRspec::Runner.worker_id}")
          1000.times { Dir['begun*'].size < count * 2 && sleep(0.01) }
        end
        results = run_workers(workers: 2, units: 2, work: work) { [current_database, User.count] }
        File.binwrite("run#{run}", Marshal.dump(results))
        exit
      end
    end
    runs.each { |pid| Process.wait(pid) }
    Array.new(count) do |run|
      said = File.read("said#{run}")
      raise "the run has failed: #{said}" unless File.exist?("run#{run}")

      [Marshal.load(File.binread("run#{run}")), said] # rubocop:disable Security/MarshalLoad -- our own child's
    end
  end

  # Without the two that SQLite keeps beside a database in use: where two processes close it at the same moment,
  # they stay until it is opened again. Beside a copy they would have been left by us.
  def sqlite_files
    Dir['*.sqlite3*'] - %w[-wal -shm].map { |ending| "frs_placeless_sqlite_test.sqlite3#{ending}" }
  end

  ENGINES.each do |engine|
    define_method(:"test_two_#{engine}_runs_without_a_place_for_a_lock_share_nothing") do
      runs, left = in_project do
        template(engine, "frs_placeless_#{engine}_test")
        runs = runs_without_a_place_for_a_lock(2)
        there = engine == 'sqlite' ? sqlite_files : existing(ActiveRecord::Base.connection)
        [runs, there.grep(/frs_placeless_#{engine}/)]
      end
      results, said = runs.transpose
      databases, users = results.flat_map(&:values).transpose

      assert_equal(4, databases.uniq.size)
      assert_equal([1], users.uniq)
      assert_equal(1, left.size, left)
      next assert_equal(['', ''], said) if engine == 'sqlite' # whose copies last for one run anyway

      said.each { |message| assert_match(/no place for the lock .*no_directory.* that no other uses, frs_pl/, message) }
    end
  end

  def test_a_run_on_databases_named_in_database_yml_without_a_place_for_a_lock_is_told
    results, said = in_project do
      template('sqlite', 'frs_told_test')
      name_by_worker(config, 'frs_told_test')
      runs_without_a_place_for_a_lock(1).first
    end

    assert_equal(%w[frs_told_test.sqlite3 frs_told_test2.sqlite3], results.values.map(&:first).sort)
    assert_match(/no place for the lock .* Should another be using frs_told_test.sqlite3, as TEST_ENV_NUMBER/, said)
  end

  def test_two_runs_on_databases_named_in_database_yml_are_told
    _out, err = capture_subprocess_io do
      in_project do
        beside_another_run('sqlite', 'frs_both_test') { run_workers(workers: 2, units: 2) }
      end
    end

    assert_match(/another run is using frs_both_test.sqlite3, frs_both_test2.sqlite3 at the same time/, err)
  end

  # Yields while a run is going on whose tests have made a table, and returns what the block does. The
  # other run goes on afterwards, on the database that it has.
  def beside_another_run(engine, name)
    template(engine, name)
    name_by_worker(config, name)
    ActiveRecord::Base.connection_handler.clear_all_connections!(:all)
    # A process for each, as a lock belongs to one and those that it forks.
    Process.wait(fork { run_workers(workers: 2) && exit!(0) })
    first = fork do
      work = lambda do |_|
        User.connection.create_table(:"made_#{FastRspec::Runner.worker_id}")
        FileUtils.touch("begun#{FastRspec::Runner.worker_id}")
        sleep(0.01) until File.exist?('told')
        User.create!
      end
      outcome = refusal { run_workers(workers: 2, units: 2, work: work) }
      File.write('first', outcome.to_s)
      exit!(0)
    end
    sleep(0.01) until File.exist?('begun0') && File.exist?('begun1')
    yield
  ensure
    FileUtils.touch('told')
    Process.wait(first) if first
  end

  ENGINES.each do |engine|
    define_method(:"test_a_#{engine}_database_that_another_run_is_using_is_not_renewed") do
      used, outdated, missing, first = in_project do
        name = "frs_beside_#{engine}_test"
        results = beside_another_run(engine, name) do
          used = run_workers(workers: 2, units: 2) { [current_database, User.connection.tables.grep(/made/)] }
          missing = refusal { run_workers(workers: 3) }
          ActiveRecord::Base.connection.execute("INSERT INTO schema_migrations (version) VALUES ('2')")
          [used, refusal { run_workers(workers: 2) }, missing]
        end
        [*results, File.read('first')]
      end

      assert_equal([['made_1']], [used[1].last])
      assert_match(/_test2.* is not up to date. It lacks .*Another run is using the databases/m, outdated)
      assert_match(/_test3.* is not there.\nAnother run is using the databases/, missing)
      assert_empty(first)
    end
  end

  # In a process that lives on, such as a watcher's, which must not keep others waiting.
  def test_a_run_that_cannot_make_the_named_databases_lets_others_go_on
    waited = in_project do
      template('sqlite', 'frs_stuck_test')
      name_by_worker(config, 'frs_stuck_test')
      File.write('frs_stuck_test2.sqlite3', 'no database at all, and not ours either' * 10)
      ActiveRecord::Base.connection_handler.clear_all_connections!(:all)
      other = fork do # before there is a lock that it would inherit
        sleep(0.01) until File.exist?('go')
        run_workers(workers: 2) && exit!(0)
      end
      message = refusal { run_workers(workers: 2) }
      FileUtils.cp('frs_stuck_test.sqlite3', 'frs_stuck_test2.sqlite3')
      FileUtils.touch('go')
      status = nil
      100.times.find { sleep(0.1) && (_, status = Process.wait2(other, Process::WNOHANG)) }
      Process.kill('KILL', other) unless status
      [message[/cannot be read/], status&.success?]
    end

    assert_equal(['cannot be read', true], waited)
  end

  # By a power failure, or for want of space.
  def test_a_record_that_was_cut_off_says_what_comes_before
    runs = FastRspec::Isolation::Databases::Runs
    seen = in_project do
      place = Dir.pwd
      Etc.define_singleton_method(:systmpdir) { place }
      Process.wait(fork { runs.number('a server') { true } && exit!(0) })
      lock = Dir['fast_rspec-*/*.1'].first
      [%(+"one"\n+"two), %(+"one"\n+), %(+"one"\n\n+"two"\n-"two"\n\0\0)].map do |record|
        File.binwrite(lock, record)
        Process.wait(fork do
          number = runs.number('a server') { |_run, unfinished| File.write('unfinished', unfinished.inspect) }
          exit!(number == 1)
        end)
        [$CHILD_STATUS.success?, File.read('unfinished'), File.read(lock)]
      end
    end

    assert_equal([[true, '["one"]', %(+"one"\n)]] * 3, seen)
  end

  # The one that began first may be the first to end.
  def test_a_run_has_shared_databases_to_itself_when_no_other_is_left
    runs = FastRspec::Isolation::Databases::Runs
    alone = in_project do
      identity = ['a server', Dir.pwd]
      run = lambda do |name|
        fork do
          File.write("alone_#{name}", runs.alone?(identity) { nil }.to_s)
          runs.share(identity)
          FileUtils.touch("shares_#{name}")
          sleep(0.01) until File.exist?("end_#{name}")
          exit!(0)
        end
      end
      start = lambda do |name|
        pid = run.call(name)
        1000.times { File.exist?("shares_#{name}") || sleep(0.01) }
        pid
      end
      finish = lambda do |name, pid|
        FileUtils.touch("end_#{name}")
        Process.wait(pid)
      end
      first = start.call('first')
      second = start.call('second')
      finish.call('first', first)
      third = start.call('third')
      finish.call('second', second)
      finish.call('third', third)
      finish.call('last', start.call('last'))
      %w[first second third last].map { |name| File.read("alone_#{name}") }
    end

    assert_equal(%w[true false false true], alone)
  end
end
