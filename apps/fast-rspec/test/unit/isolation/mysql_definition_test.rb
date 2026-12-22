# frozen_string_literal: true

require 'fast_rspec/isolation'
require 'fast_rspec/isolation/databases/mysql_definition'

class MysqlDefinitionTest < Minitest::Test
  Definition = FastRspec::Isolation::Databases::MysqlDefinition

  def test_the_database_is_found_however_it_is_written
    { 'SELECT * FROM app_test.users' => 'SELECT * FROM clone.users',
      'SELECT * FROM `app_test`.`users`' => 'SELECT * FROM clone.`users`',
      "DELETE FROM app_test\n. users" => 'DELETE FROM clone.users',
      'SELECT app_test.users.id FROM app_test.users' => 'SELECT clone.users.id FROM clone.users' }
      .each { |sql, expected| assert_equal expected, requalify(sql) }
  end

  def test_what_only_looks_like_it_stays
    ["SELECT 'app_test.users'", "SELECT 'it''s app_test.users', 'a\\' app_test.users'", 'SELECT "app_test.users"',
     'SELECT `app_test.users`.id', 'SELECT my_app_test.users.id', 'SELECT 1 -- app_test.users',
     "SELECT 1 # app_test.users\n", 'SELECT 1 /* app_test.users */', 'SELECT app_test FROM users']
      .each { |sql| assert_equal sql, requalify(sql) }
  end

  def test_the_sql_mode_decides_what_quotes_mean
    assert_equal 'SELECT * FROM clone."users"', requalify('SELECT * FROM "app_test"."users"', modes: 'ANSI_QUOTES')
    # Without escapes the first string ends at its second quote.
    assert_equal "SELECT 'a\\', clone.users.id, 'b'",
                 requalify("SELECT 'a\\', app_test.users.id, 'b'", modes: 'NO_BACKSLASH_ESCAPES')
  end

  def test_case_counts_unless_the_server_folds_it
    assert_equal 'SELECT * FROM App_Test.users', requalify('SELECT * FROM App_Test.users')
    assert_equal 'SELECT * FROM clone.users', requalify('SELECT * FROM App_Test.users', folds_case: true)
  end

  private

  def requalify(sql, **) = Definition.new('app_test', **).requalify(sql, 'clone.')
end
