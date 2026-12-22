# frozen_string_literal: true

require 'fast_rspec/isolation'
require 'fast_rspec/isolation/databases/mysql_definition'

class MysqlDefinitionTest < Minitest::Test
  Definition = FastRspec::Isolation::Databases::MysqlDefinition

  def test_the_database_is_found_however_it_is_written
    { 'SELECT * FROM app_test.users' => 'SELECT * FROM `clone`.users',
      'SELECT * FROM `app_test`.`users`' => 'SELECT * FROM `clone`.`users`',
      "DELETE FROM app_test\n. users" => "DELETE FROM `clone`\n. users",
      'INSERT INTO app_test /* seed */ . users' => 'INSERT INTO `clone` /* seed */ . users',
      'SELECT app_test.users.id FROM app_test.users' => 'SELECT `clone`.users.id FROM `clone`.users' }
      .each { |sql, expected| assert_equal expected, requalify(sql) }
  end

  def test_what_only_looks_like_it_stays
    ["SELECT 'app_test.users'", "SELECT 'it''s app_test.users', 'a\\' app_test.users'", 'SELECT "app_test.users"',
     'SELECT `app_test.users`.id', 'SELECT `a``app_test`.id', 'SELECT my_app_test.users.id', 'SET @app_test.users = 1',
     'SELECT u.app_test.users', 'SELECT 1 -- app_test.users', "SELECT 1 # app_test.users\n",
     'SELECT 1 /* app_test.users */', 'SELECT app_test FROM users']
      .each { |sql| assert_equal sql, requalify(sql) }
  end

  def test_the_name_used_for_something_else_as_well_is_refused
    ['SELECT app_test.id FROM app_test.users AS app_test', '(app_test INT) CREATE TABLE app_test.id (n INT)',
     'SELECT app_test.id FROM app_test.app_test'].each do |sql|
      assert_includes refusal(sql), 'also uses that name for a table, a column, an alias or a parameter'
    end
    # Never in front of a dot, it cannot be mistaken for the database.
    assert_equal 'SELECT id AS app_test FROM users', requalify('SELECT id AS app_test FROM users')
  end

  # What a procedure prepares is a string here, and would run against the template.
  def test_the_name_in_a_string_is_refused_where_strings_are_prepared
    ["PREPARE s FROM 'DELETE FROM app_test.users'", "SET @sql = CONCAT('INSERT INTO `app_test`', '.events')",
     "CALL run('DELETE FROM app_t\\est.users')", "CALL run('SELECT ''it\\'s'', id FROM app_test.users')",
     'CALL run("CALL run(\'DELETE FROM app_test.users\')")'].each do |sql|
      assert_includes refusal(sql, prepares: true), 'names it in a string, which may be SQL to run'
    end
    assert_includes refusal("CALL run('App_Test.users')", prepares: true, folds_case: true), 'names it in a string'
    assert_includes refusal("CALL run('DELETE FROM `a``b`.users')", of: 'a`b', prepares: true), 'names it in a string'
  end

  def test_other_strings_are_free_where_strings_are_prepared
    ["CALL run('DELETE FROM users')", "SELECT 'my_app_test.users'", "SELECT 'app\\ntest.users'",
     "CALL run('DELETE FROM `app_test.users`')"].each do |sql|
      assert_equal sql, requalify(sql, prepares: true)
    end
    without_escapes = "SELECT 'app_t\\est.users'"

    assert_equal without_escapes, requalify(without_escapes, prepares: true, modes: 'NO_BACKSLASH_ESCAPES')
  end

  def test_an_account_of_the_same_name_is_not_the_database
    { 'DEFINER=`app_test`@`localhost` PROCEDURE' => 'DEFINER=`app_test`@`localhost` PROCEDURE',
      'DEFINER=root@`app_test` PROCEDURE' => 'DEFINER=root@`app_test` PROCEDURE' }.each do |account, expected|
      assert_equal "#{expected} DELETE FROM `clone`.users", requalify("#{account} DELETE FROM app_test.users")
    end
  end

  def test_the_sql_mode_decides_what_quotes_mean
    { '"app_test"."users"' => '`clone`."users"', '"app_test.users"' => '"app_test.users"',
      '"a#", app_test.users' => '"a#", `clone`.users', '\'a#\', app_test.users' => '\'a#\', `clone`.users' }
      .each { |sql, expected| assert_equal expected, requalify(sql, modes: 'ANSI_QUOTES') }
    # Without escapes the first string ends at its second quote.
    assert_equal "SELECT 'a\\', `clone`.users.id, 'b'",
                 requalify("SELECT 'a\\', app_test.users.id, 'b'", modes: 'NO_BACKSLASH_ESCAPES')
  end

  def test_case_counts_unless_the_server_folds_it
    assert_equal 'SELECT * FROM App_Test.users', requalify('SELECT * FROM App_Test.users')
    assert_equal 'SELECT * FROM `clone`.users', requalify('SELECT * FROM App_Test.users', folds_case: true)
  end

  private

  def refusal(sql, **) = assert_raises(FastRspec::Isolation::Error) { requalify(sql, **) }.message

  def requalify(sql, of: 'app_test', **) = Definition.new(of, **).requalify(sql, '`clone`')
end
