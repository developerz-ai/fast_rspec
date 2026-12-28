# frozen_string_literal: true

require 'fast_rspec/isolation'
require 'fast_rspec/isolation/databases/mysql'

class ServerEngineTest < Minitest::Test
  Databases = FastRspec::Isolation::Databases
  Item = Databases::MysqlObjects::Item

  # Answers no question, and keeps them.
  class Session
    def asked = @asked ||= []
    def rows(sql) = (asked << sql) && []
    def quote(value) = "'#{value}'"
    def quote_name(name) = "`#{name}`"
  end

  def engine(kind = Databases::Postgresql, **state)
    kind.new(nil, 'app_test').tap do |engine|
      state.each { |name, value| engine.instance_variable_set(:"@#{name}", value) }
    end
  end

  # PostgreSQL has a lock for each, and runs out of them.
  def test_hundreds_of_tables_are_not_asked_in_one_query
    session = Session.new
    engine(Databases::Mysql).send(:with_rows, session, Array.new(120) { |number| "table_#{number}" })

    assert_equal([50, 50, 20], session.asked.map { |sql| sql.scan('EXISTS').size })
  end

  def test_no_tables_are_no_query
    session = Session.new

    assert_empty(engine(Databases::Mysql).send(:with_rows, session, []))
    assert_empty(session.asked)
  end

  def test_a_worker_for_which_the_server_has_no_connection
    full = engine(room: 2)
    error = assert_raises(FastRspec::Runner::Unfit) { full.admit(2) }

    assert_nil(full.admit(1))
    assert_match(/server of app_test has room for 2 more connections.*max_connections, or set FAST_RSPEC_WORKERS/,
                 error.message)
  end

  # It may be wrong about that, and without any worker there is no run.
  def test_the_first_worker_tries_in_any_case = assert_nil(engine(room: -3).admit(0))

  def test_a_server_that_turns_a_worker_away
    ['FATAL:  sorry, too many clients already', 'FATAL:  too many connections for role "app"',
     'FATAL:  remaining connection slots are reserved for roles with the SUPERUSER attribute',
     '1040: Too many connections', "1203: User app already has more than 'max_user_connections' active connections"]
      .each do |answer|
      error = assert_raises(FastRspec::Runner::Unfit) { engine.send(:explaining, 'app_test_3') { raise "#{answer}\n" } }

      assert_operator(error.message, :start_with?, "#{answer}. Every worker needs a connection", answer)
    end
  end

  def test_any_other_error_stays_what_it_is
    assert_raises(ArgumentError) { engine.send(:explaining, 'app_test_3') { raise ArgumentError, 'syntax error' } }
  end

  def table(sql, name: 'users') = Item.new('TABLE', name, sql, {})

  # MySQL says more of a column in a copy than in what was copied.
  def test_a_table_is_the_same_as_its_copy
    [["`name` text COLLATE utf8mb4_bin COMMENT 'x CHARACTER SET a COLLATE b'",
      "`name` text CHARACTER SET utf8mb4 COLLATE utf8mb4_bin COMMENT 'x CHARACTER SET a COLLATE b'", true],
     ["`name` text COMMENT 'x CHARACTER SET a COLLATE b'", "`name` text COMMENT 'x COLLATE b'", false],
     ['`name` text', '`name` varchar(20)', false]].each do |original, copy, same|
      assert_equal(same, table(original) == table(copy), copy)
    end
    refute_equal(table('`name` text'), table('`name` text', name: 'posts'))
  end

  def test_only_what_differs_is_dropped_and_made_again
    engine = engine(Databases::Mysql, elsewhere: [], copied: [])
    kinds = Databases::MysqlObjects::KINDS.to_h { |kind| [kind, []] }
    dropped = []
    present = kinds.merge('TABLE' => [table('old'), table('same', name: 'posts'), table('gone', name: 'pets')])
    present['TABLE'].each { |item| item.define_singleton_method(:drop) { |_session| dropped << name } }
    wanted = kinds.merge('TABLE' => [table('new'), table('same', name: 'posts'), table('more', name: 'logs')])
    missing = engine.send(:drop_outdated, Session.new, present, wanted)

    assert_equal([%w[users pets], %w[users logs]], [dropped, missing.map(&:name)])
  end
end
