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

  def test_redis_key_positions_follow_the_servers_description
    spec = Isolation::Redis::KeyPositions::Spec

    found = { get: [spec.new(1, 1, 1), 2], mset: [spec.new(1, -1, 2), 5], blpop: [spec.new(1, -2, 1), 4],
              ping: [spec.new(0, 0, 0), 1] }.transform_values { |rule, size| rule.positions(size) }

    assert_equal({ get: [1], mset: [1, 3], blpop: [1, 2], ping: [] }, found)
  end
end
