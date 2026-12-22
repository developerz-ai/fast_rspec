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

  # An alias or a parameter of the same name is told by what follows it.
  def test_something_else_called_like_the_database_stays
    { 'SELECT app_test.id, app_test.* FROM app_test.users AS app_test' =>
        'SELECT app_test.id, app_test.* FROM `clone`.users AS app_test',
      '(app_test INT) CALL app_test.WRITE_ROW(app_test)' => '(app_test INT) CALL `clone`.WRITE_ROW(app_test)' }
      .each { |sql, expected| assert_equal expected, requalify(sql) }
  end

  # `scratch` may be a table the routine creates; `role` is a table and a column.
  def test_what_could_be_meant_either_way_is_refused
    %w[scratch role].each do |name|
      error = assert_raises(FastRspec::Isolation::Error) do
        requalify("(app_test INT) INSERT INTO app_test.#{name} VALUES (app_test)")
      end

      assert_includes error.message, "app_test.#{name} could be meant either way"
    end
    assert_equal 'CREATE TABLE `clone`.scratch (id INT)', requalify('CREATE TABLE app_test.scratch (id INT)')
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

  def requalify(sql, **)
    names = Definition::Names.new(%w[users role], %w[write_row], %w[id role])
    Definition.new('app_test', names, **).requalify(sql, '`clone`')
  end
end
