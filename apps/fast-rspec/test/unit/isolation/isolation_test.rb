# frozen_string_literal: true

require 'tmpdir'
require 'fast_rspec/isolation'

class IsolationTest < Minitest::Test
  Isolation = FastRspec::Isolation
  SQLite = Isolation::Databases::SQLite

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

  def test_an_overlong_name_is_cut_before_the_worker_number
    engine = Isolation::Databases::Postgresql.new(nil, "#{'x' * 58}_test")
    names = [0, 11].map { |id| engine.send(:clone_name, id) }

    assert_equal([63, 63], names.map(&:size))
    assert_equal(2, names.uniq.size)
  end

  # PostgreSQL counts bytes: cut by characters, the name would lose its suffix and become the template's.
  def test_an_overlong_name_is_cut_in_bytes_and_never_mid_character
    template = "#{'é' * 31}x"
    names = [0, 1].map { |id| Isolation::Databases::Postgresql.new(nil, template).send(:clone_name, id) }

    assert_equal([true], names.map { |name| name.bytesize <= 63 && name.valid_encoding? }.uniq)
    assert_equal(["#{'é' * 30}_0", "#{'é' * 30}_1"], names.map { |name| name.tr('-', '_') })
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
