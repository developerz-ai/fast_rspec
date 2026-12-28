# frozen_string_literal: true

require_relative 'runs_helper'

# What a run finds in the PostgreSQL clones of the last one, and when these are not made anew.
# rubocop:disable-next Metrics/AbcSize, Metrics/MethodLength -- a test here is a scenario told from start to end
class ReuseTest < Minitest::Test
  include RunsHelper

  # A table that is truncated has another file.
  FILE = "SELECT pg_relation_filenode('users')"

  def rolled_back
    User.transaction do
      yield
      raise ActiveRecord::Rollback
    end
  end

  def test_what_is_rolled_back_leaves_the_tables_as_they_are
    seen = in_project do
      template('postgres', 'frs_rolled_test')
      runs(3, -> { [value(DATABASE), value(FILE), User.count] }) { rolled_back { Post.create! && User.create! } }
    end

    assert_equal(1, seen.uniq.size, seen.inspect)
    assert_equal([0], seen.flatten(1).map(&:last).uniq)
  end

  def test_what_is_left_is_deleted_and_with_it_what_refers_to_it
    seen, ids = in_project do
      template('postgres', 'frs_leaving_test')
      execute('CREATE TABLE pets (id serial, user_id bigint REFERENCES users)')
      count = -> { [value(DATABASE), User.count, value('SELECT COUNT(*) FROM pets')] }
      [runs(3, count) { execute("INSERT INTO pets (user_id) VALUES (#{User.create!.id})") },
       run_workers(workers: 2) { [User.create!.id, value('INSERT INTO pets DEFAULT VALUES RETURNING id')] }.values]
    end

    assert_equal(1, seen.uniq.size, seen.inspect)
    assert_equal([[0, 0]], seen.flatten(1).map { |_, *counts| counts }.uniq)
    assert_equal([[1, 1]] * 2, ids)
  end

  # Every worker does before its first test. What the parent has found out is not asked again.
  def test_a_clone_is_used_again_after_a_few_questions
    asked = in_project do
      template('postgres', 'frs_asked_test')
      run_workers(workers: 2)
      ActiveSupport::Notifications.subscribe('sql.active_record') do |*, event|
        id = FastRspec::Runner.worker_id
        File.write("asked#{id}", "#{event[:sql].tr("\n", ' ')}\n", mode: 'a') if id && event[:name] != 'SCHEMA'
      end
      run_workers(workers: 2)
      [0, 1].map { |id| File.readlines("asked#{id}") }
    end

    asked.each do |statements|
      assert_operator(statements.size, :<=, 12, statements.join)
      assert_equal(1, statements.grep(/FROM pg_attribute/).size)
      assert_empty(statements.grep(/string_agg/))
    end
  end

  # A copy may take longer than any query of the app is to take.
  def test_no_limit_of_the_apps_ends_what_makes_a_clone
    limits = in_project do
      template('postgres', 'frs_limited_test')
      connect(ActiveRecord::Base.connection_db_config.configuration_hash
                                .merge(variables: { statement_timeout: '5min' }).stringify_keys)
      databases = FastRspec::Isolation::Databases
      connector = databases::ActiveRecordStore::Connector.new(ActiveRecord::Base.connection_db_config, nil)
      show = 'SHOW statement_timeout'
      [value(show), databases::Postgresql.new(connector, 'frs_limited_test').send(:session, 'postgres') do |session|
        session.rows(show).first.first
      end]
    end

    assert_equal(%w[5min 0], limits)
  end

  # After a migration, say. The second run of what failed has the number of a worker that has gone.
  def test_a_clone_that_was_made_in_this_run_will_do_for_a_second_run
    seen = in_project do
      template('postgres', 'frs_second_test')
      work = lambda do |unit|
        sleep 0.02
        next if unit.positive? || File.exist?('failed')

        FileUtils.touch('failed')
        raise 'only the first time'
      end
      run_workers(workers: 2, work: work) do
        File.write('seen', "#{FastRspec::Runner.worker_id} #{value(DATABASE)}\n", mode: 'a')
      end
      File.readlines('seen', chomp: true)
    end

    assert_equal([3, 2], [seen.size, seen.uniq.size], seen.inspect)
  end

  # Where the server's own VACUUM does not come by.
  def test_what_is_rolled_back_does_not_pile_up
    sizes = in_project do
      template('postgres', 'frs_bloated_test')
      execute('ALTER TABLE users SET (autovacuum_enabled = off)')
      runs(3, -> { value("SELECT pg_table_size('users')") }) do
        rolled_back { execute("INSERT INTO users (name) SELECT repeat('x', 100) FROM generate_series(1, 20000)") }
      end
    end

    assert_operator(sizes.flatten.max, :<, 100_000)
  end

  # A process that a test has left behind, say. Its rows would show up as soon as it is done.
  def test_a_transaction_that_has_not_come_to_its_end
    seen, late = in_project do
      template('postgres', 'frs_late_test')
      config = ActiveRecord::Base.connection_db_config.configuration_hash
      runs(1, -> {}) { nil }
      reader, writer = IO.pipe
      left = fork do
        connect(config.merge(database: clone_name('frs_late_test', 0)).stringify_keys)
        execute('BEGIN', "INSERT INTO users (name) VALUES ('late')")
        FileUtils.touch('written')
        sleep(0.01) until File.exist?('go on')
        writer.write(refusal { execute('COMMIT') } || 'committed')
        exit!(true)
      end
      writer.close
      sleep(0.01) until File.exist?('written')
      see = lambda do
        FileUtils.touch('go on') if FastRspec::Runner.worker_id.zero?
        sleep 0.5
        User.count
      end
      seen = runs(1, see) { nil }
      Process.wait(left)
      [seen, reader.read]
    end

    assert_equal([[0, 0]], seen)
    refute_equal('committed', late)
  end

  # Those of the template are not deleted, so they have to be the same as in the template. Returns the databases of
  # the workers of two runs, and what all of them saw. The block can change the template first.
  def seeded(name, work)
    in_project do
      template('postgres', name)
      User.create!(name: 'seed')
      see = -> { [value(DATABASE), [User.pluck(:name), Post.count, User.maximum(:id)]] }
      first = runs(1, see, &work)
      yield if block_given?
      (first + runs(1, see, &work)).map(&:transpose).transpose
    end
  end

  def test_a_clone_of_a_template_with_rows_is_used_again
    databases, seen = seeded('frs_seeded_test', lambda do
      rolled_back { User.first.update!(name: 'other') && User.create! }
      Post.create!
    end)

    assert_equal(databases.first, databases.last)
    assert_equal([[['seed'], 0, 1]], seen.flatten(1).uniq)
  end

  { 'changed' => -> { User.first.update!(name: 'other') },
    'replaced' => -> { [User.create!(name: 'seed'), User.first.destroy!] } }.each do |what, work|
    define_method(:"test_a_clone_in_which_a_row_of_the_template_was_#{what}") do
      databases, seen = seeded("frs_#{what}_test", work)

      refute_equal(databases.first, databases.last)
      assert_equal([[['seed'], 0, 1]], seen.flatten(1).uniq)
    end
  end

  def test_rows_that_the_template_has_since_the_last_run
    databases, seen = seeded('frs_newer_test', -> {}) { User.first.update!(name: 'new') }

    refute_equal(databases.first, databases.last)
    assert_equal([[[['seed'], 0, 1]] * 2, [[['new'], 0, 1]] * 2], seen)
  end

  # The template has a row in a table that refers to one without, which TRUNCATE would empty as well.
  def test_rows_of_the_template_that_refer_to_a_table_a_test_has_used
    seen = in_project do
      template('postgres', 'frs_referring_test')
      execute('CREATE TABLE pets (id serial, user_id bigint REFERENCES users)', 'INSERT INTO pets DEFAULT VALUES')
      runs(3, -> { [User.count, value('SELECT COUNT(*) FROM pets')] }) { User.create! }
    end

    assert_equal([[0, 1]], seen.flatten(1).uniq)
  end

  # Runs that Rails' `parallelize` divides have the schema only, others the rows as well, by turns.
  def test_runs_with_rows_and_without
    seen = in_project do
      require 'active_record/test_databases'
      template('postgres', 'frs_turns_test')
      User.create!(name: 'seed')
      [false, true, false, true].map do |schema_only|
        FastRspec::Isolation::Databases.schema_only = schema_only
        runs(1, -> { User.pluck(:name) }) { User.create!(name: 'left') }
      end
    end

    assert_equal([[[['seed']] * 2], [[[]] * 2]] * 2, seen)
  end

  # An owner whose own policies hide rows from it would leave them for the next run to find.
  def test_rows_that_a_policy_hides
    counts = in_project do
      template('postgres', 'frs_hidden_test')
      root = ActiveRecord::Base.connection_db_config.configuration_hash.stringify_keys
      as_owner(root)
      execute('ALTER TABLE users ENABLE ROW LEVEL SECURITY', 'ALTER TABLE users FORCE ROW LEVEL SECURITY',
              'CREATE POLICY writing ON users FOR INSERT WITH CHECK (true)',
              "CREATE POLICY reading ON users FOR SELECT USING (current_setting('application_name') = 'all')")
      see = lambda do
        execute("SET application_name = 'all'")
        User.count
      end
      runs(3, see) { User.create! }
    end

    assert_equal([[0, 0]] * 3, counts)
  end
end
