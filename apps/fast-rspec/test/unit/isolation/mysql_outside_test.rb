# frozen_string_literal: true

require 'fast_rspec/isolation'
require 'fast_rspec/isolation/databases/mysql_outside'

class MysqlOutsideTest < Minitest::Test
  Item = FastRspec::Isolation::Databases::MysqlObjects::Item
  Sibling = Struct.new(:place)

  # An engine for app_test, which is cloned together with app-audit. The server also has a database `other`.
  class Engine
    include FastRspec::Isolation::Databases::MysqlOutside

    def initialize(tables: [], code: [], events: [], folds_case: false)
      @template = 'app_test'
      @folds_case = folds_case
      @siblings = [Sibling.new('app_test'), Sibling.new('app-audit')]
      @marks = %w[app_test app-audit app_test_0 other information_schema].to_h { |name| [name, nil] }
      @elsewhere = tables.map(&:name)
      @items = { 'TABLE' => tables, 'FUNCTION' => [], 'PROCEDURE' => [], 'VIEW' => code, 'TRIGGER' => [],
                 'EVENT' => events }
    end

    def said = @said ||= []
    def place(name) = @folds_case ? name.downcase : name
    def warn(line) = said << line
    public :mention_what_is_outside, :confined
  end

  def table(options) = Item.new('TABLE', 'logs', "CREATE TABLE `logs` (\n  `id` int DEFAULT NULL\n) ENGINE=#{options}")
  def view(sql) = Item.new('VIEW', 'names', "CREATE VIEW `names` AS #{sql}")

  def event(body, state: 'ENABLE')
    schedule = 'ON SCHEDULE EVERY 1 DAY ON COMPLETION NOT PRESERVE'
    Item.new('EVENT', 'tidy', "CREATE EVENT `tidy` #{schedule} #{state} DO #{body}")
  end

  def said(**) = Engine.new(**).tap(&:mention_what_is_outside).said

  def test_a_merge_table_is_shared_if_one_of_its_tables_is
    ['(`one`,`two`)', '(`app-audit`.`one`,`two`)'].each do |union|
      assert_empty(said(tables: [table("MRG_MyISAM DEFAULT CHARSET=latin1 INSERT_METHOD=LAST UNION=#{union}")]))
    end
    ['(`one`,`other`.`two`)', '(`app``_test`.`one`)', '(`one`,`a),b`.`two`)', '(`App_Test`.`one`)'].each do |union|
      assert_match(/share the rows of logs in app_test/, said(tables: [table("MRG_MYISAM UNION=#{union}")]).join, union)
    end
    assert_empty(said(tables: [table('MRG_MyISAM UNION=(`App_Test`.`one`)')], folds_case: true))
  end

  def test_other_engines_are_always_shared
    ["FEDERATED CONNECTION='mysql://here/app_test/logs'", 'SPIDER', 'SOMETHING_NEW'].each do |options|
      assert_equal(1, said(tables: [table(options)]).size)
    end
  end

  # In code of any kind, for one may call the other.
  def test_events_are_off_where_something_names_another_database
    tidy = event('DELETE FROM `app_test`.`users`')
    ['SELECT 1 FROM `other`.`logs`', 'SELECT 1 FROM other . logs', 'SELECT "DELETE FROM other.logs"'].each do |sql|
      engine = Engine.new(code: [view(sql)], events: [tidy])
      engine.mention_what_is_outside

      assert_equal(tidy.sql.sub(' ENABLE DO', ' DISABLE DO'), engine.confined(tidy))
      assert_match(/events are switched off in the workers' copies of app_test/, engine.said.join)
    end
  end

  def test_events_that_stay_in_the_databases_of_the_run_are_as_they_were
    code = view('SELECT `another`.`id` FROM `app-audit`.`logs` `another`, `information_schema`.`tables` `brother`')
    tidy = event("DELETE FROM users WHERE name = ' ON COMPLETION PRESERVE ENABLE'")
    engine = Engine.new(code: [code], events: [tidy])
    engine.mention_what_is_outside

    assert_equal([tidy.sql, code.sql, []], [engine.confined(tidy), engine.confined(code), engine.said])
  end

  def test_nothing_is_said_of_events_that_are_off_anyway
    off = event('DELETE FROM other.logs', state: 'DISABLE')
    engine = Engine.new(events: [off])
    engine.mention_what_is_outside

    assert_equal([off.sql, []], [engine.confined(off), engine.said])
  end
end
