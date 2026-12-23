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
    ["SELECT 'my_app_test.users'", 'SELECT "app_test2.users"', 'SELECT `app_test.users`.id',
     'SELECT `a``app_test`.id', 'SELECT my_app_test.users.id', 'SET @app_test.users = 1',
     'SELECT u.app_test.users', 'SELECT 1 -- app_test.users', "SELECT 1 # app_test.users\n",
     'SELECT 1 /* app_test.users */', 'SELECT app_test FROM users']
      .each { |sql| assert_equal sql, requalify(sql) }
  end

  def test_the_name_used_for_something_else_as_well_is_refused
    ['SELECT app_test.id FROM app_test.users AS app_test', '(app_test INT) CREATE TABLE app_test.id (n INT)',
     'SELECT app_test.id FROM app_test.app_test'].each do |sql|
      assert_includes refusal(sql), 'also uses the name app_test for a table, a column, an alias or a parameter'
    end
    # Never in front of a dot, it cannot be mistaken for the database.
    assert_equal 'SELECT id AS app_test FROM users', requalify('SELECT id AS app_test FROM users')
  end

  # Something may prepare it, and would run it against the template.
  def test_the_name_in_a_string_is_refused_however_it_is_written
    ["PREPARE s FROM 'DELETE FROM app_test.users'", "CALL other.run('DELETE FROM app_t\\est.users')",
     "SET @sql = CONCAT('INSERT INTO app_', 'test.events')", 'CALL run("CALL run(\'DELETE FROM app_t\\\\est.users\')")',
     "EXECUTE IMMEDIATE 'SELECT ''it\\'s'' FROM\\napp_test.users'", 'SELECT "app_test"'].each do |sql|
      assert_includes refusal(sql), 'names app_test in a string, which may be SQL to run', sql
    end
    assert_includes refusal("CALL run('App_Test.users')", folds_case: true), 'names app_test in a string'
  end

  def test_nor_does_a_name_with_quotes_or_signs_get_through
    { 'a`b' => "CALL run('DELETE FROM `a``b`.users')", "a'b" => "CALL run('DELETE FROM `a''b`.users')",
      'app-test' => %q(CALL run('DELETE FROM "app-test".users')) }.each do |database, sql|
      assert_includes refusal(sql, of: database), "names #{database} in a string"
      assert_includes refusal(sql, of: database, modes: 'NO_BACKSLASH_ESCAPES'), "names #{database} in a string"
    end
  end

  # Which servers run what is in one, its version number says, and the letter for MariaDB.
  def test_the_name_near_a_conditional_comment_is_refused
    ['DELETE FROM app_test/*!80000 .*/users', 'DELETE FROM /*M! other. */ app_test.users',
     'DELETE FROM /*!99999 # */ app_test.users', "DELETE FROM /*!99999 ' */ app_test.users",
     'DELETE FROM /*!80000 app_test.*/users', 'DELETE FROM /*M!100500 app_test.*/users'].each do |sql|
      assert_includes refusal(sql), 'has a /*! comment and names app_test'
    end
    assert_equal 'DELETE FROM /*!80000 users */', requalify('DELETE FROM /*!80000 users */')
    assert_equal "SELECT '/*!' FROM `clone`.users", requalify("SELECT '/*!' FROM app_test.users")
  end

  # `\Z` is a control character, which ends a word. `\z` is a z.
  def test_an_escape_is_read_in_its_own_case
    [false, true].each do |folds_case|
      assert_includes refusal("CALL run('DELETE FROM\\Zapp_test.users')", folds_case: folds_case), 'in a string'
      assert_includes refusal("CALL run('app_\\zest.users')", of: 'app_zest', folds_case: folds_case), 'in a string'
    end
  end

  # The server writes it, in one way only. What is in its strings is a default or a comment.
  def test_nothing_in_the_definition_of_a_table_is_refused
    sql = "CREATE TABLE `app_test`(`n` int COMMENT 'app_test.n', FOREIGN KEY(`n`) REFERENCES `app_test`.`users` (`id`))"

    assert_equal sql.sub('`app_test`.`users`', '`clone`.`users`'), requalify(sql, strict: false)
  end

  # Other databases of the run have clones as well.
  def test_every_database_of_the_run_is_found
    clones = { 'app_test' => '`one`', 'app-audit' => '`two`' }
    definition = Definition.new(clones, folds_case: true)

    assert_equal 'INSERT INTO `two`.logs SELECT `one`.users.id FROM `one`.users',
                 definition.requalify('INSERT INTO `App-Audit`.logs SELECT app_test.users.id FROM app_test.users')
    { "CALL run('DELETE FROM `app-audit`.logs')" => 'names app-audit in a string',
      'DELETE FROM /*!80000 other.*/ `app-audit`.logs' => 'has a /*! comment and names app-audit',
      'SELECT * FROM `app-audit`.logs AS `app-audit`' => 'also uses the name app-audit' }.each do |sql, reason|
      error = assert_raises(FastRspec::Isolation::Error) { definition.requalify(sql) }

      assert_includes error.message, reason
    end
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

  def requalify(sql, of: 'app_test', **) = Definition.new({ of => '`clone`' }, **).requalify(sql)
end
