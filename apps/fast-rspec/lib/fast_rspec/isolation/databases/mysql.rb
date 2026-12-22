# frozen_string_literal: true

require 'fast_rspec/isolation/databases/mysql_definition'
require 'fast_rspec/isolation/databases/server_engine'

module FastRspec
  module Isolation
    module Databases
      # MySQL cannot copy a database, so its objects are replayed from SHOW CREATE and its rows
      # copied from one database to the other on the server.
      class Mysql < ServerEngine
        MAX_NAME = 64
        NAME_UNIT = 'characters'
        # An id of 0 must be copied as it is.
        COPYING_MODE = 'NO_AUTO_VALUE_ON_ZERO'
        MIGRATION_TABLES = %w[schema_migrations ar_internal_metadata schema_info].freeze
        # Asked of servers with the column they read: CHECK constraints came with MySQL 8.0.16
        # and MariaDB 10.2, and only MySQL can stop enforcing one.
        OPTIONAL_QUERIES = {
          %w[CHECK_CONSTRAINTS CHECK_CLAUSE] => 'SELECT constraint_name, check_clause ' \
                                                'FROM information_schema.check_constraints ' \
                                                'WHERE constraint_schema = %<db>s ORDER BY 1',
          %w[TABLE_CONSTRAINTS ENFORCED] => 'SELECT table_name, constraint_name, enforced ' \
                                            'FROM information_schema.table_constraints ' \
                                            'WHERE constraint_schema = %<db>s ' \
                                            "AND constraint_type = 'CHECK' ORDER BY 1, 2"
        }.freeze

        SCHEMA_QUERIES = [
          'SELECT table_name, column_name, ordinal_position, column_type, is_nullable, column_default, extra, ' \
          'collation_name, generation_expression ' \
          'FROM information_schema.columns WHERE table_schema = %<db>s ORDER BY 1, 3',
          'SELECT table_name, index_name, seq_in_index, column_name, sub_part, non_unique, index_type ' \
          'FROM information_schema.statistics WHERE table_schema = %<db>s ORDER BY 1, 2, 3',
          'SELECT table_name, constraint_name, column_name, referenced_table_name, referenced_column_name ' \
          'FROM information_schema.key_column_usage WHERE table_schema = %<db>s ORDER BY 1, 2, ordinal_position',
          'SELECT constraint_name, update_rule, delete_rule ' \
          'FROM information_schema.referential_constraints WHERE constraint_schema = %<db>s ORDER BY 1'
        ].freeze
        # The last column is SQL, which may name the database, the one before the sql_mode it is for.
        DEFINITION_QUERIES = [
          "SELECT table_name, '' AS sql_mode, view_definition " \
          'FROM information_schema.views WHERE table_schema = %<db>s ORDER BY 1',
          'SELECT trigger_name, event_object_table, action_timing, event_manipulation, sql_mode, action_statement ' \
          'FROM information_schema.triggers WHERE trigger_schema = %<db>s ORDER BY 1',
          'SELECT routine_name, routine_type, sql_mode, routine_definition ' \
          'FROM information_schema.routines WHERE routine_schema = %<db>s ORDER BY 1, 2'
        ].freeze

        private

        # The default on Windows and macOS, and a setting on Linux.
        def folds_case?(session) = session.rows('SELECT @@lower_case_table_names').flatten.first.to_i.positive?

        def reset(name)
          return false unless @existing.include?(name)

          within(name) do |session|
            next false unless signature(session, name) == @signature && !insert_triggers?(session)

            non_empty_tables(session).each { |table| session.execute("TRUNCATE TABLE #{session.quote_name(table)}") }
            copy_rows(session)
            true
          end
        end

        def recreate(name)
          @connector.session(nil) do |session|
            target = session.quote_name(name)
            charset, collation = session.rows(<<~SQL).first
              SELECT default_character_set_name, default_collation_name
              FROM information_schema.schemata WHERE schema_name = #{session.quote(@template)}
            SQL
            session.execute("DROP DATABASE IF EXISTS #{target}")
            session.execute("CREATE DATABASE #{target} CHARACTER SET #{charset} COLLATE #{collation}")
          end
          within(name) { |session| replay(session, name) }
        end

        # Copying seed rows into a clone whose triggers exist would run them a second time.
        def insert_triggers?(session)
          @seeded.intersect?(names(session, <<~SQL))
            SELECT event_object_table FROM information_schema.triggers
            WHERE trigger_schema = %<db>s AND event_manipulation = 'INSERT'
          SQL
        end

        # Routines come first because views may call them, triggers last so that copying rows
        # does not fire them.
        def replay(session, name)
          tables = tables(session, @template) + (MIGRATION_TABLES & all_tables(session, @template))
          tables.each { |table| session.execute(show_create(session, 'TABLE', table)[1]) }
          copy_rows(session, @seeded + (MIGRATION_TABLES & tables))
          routines(session).each { |routine, type| create(session, type, routine, name) }
          create_views(session, name)
          triggers(session).each { |trigger| create(session, 'TRIGGER', trigger, name) }
        end

        # Tables may be created and emptied in any order without foreign key checks.
        def within(name)
          @connector.session(name) do |session|
            session.execute('SET SESSION foreign_key_checks = 0')
            use_modes(session, COPYING_MODE)
            yield session
          end
        end

        def use_modes(session, modes) = session.execute("SET SESSION sql_mode = #{session.quote(modes)}")

        def show_create(session, type, name)
          session.rows("SHOW CREATE #{type} #{template_ref(session, name)}").first
        end

        # Unlike tables, these may spell out the database of everything they mention. Routines and
        # triggers run under the sql_mode they were created with, which the server lists first.
        def create(session, type, object, name)
          _, *modes, sql = show_create(session, type, object).first(type == 'VIEW' ? 2 : 3)
          sql = requalify(session, sql, modes.join, from: @template, to: session.quote_name(name))
          modes.empty? ? session.execute(sql) : with_modes(session, modes.first) { session.execute(sql) }
        end

        def requalify(session, sql, modes, from:, to:)
          @names ||= MysqlDefinition::Names.new(
            all_tables(session, @template, type: nil), routines(session).map(&:first),
            names(session, 'SELECT DISTINCT column_name FROM information_schema.columns WHERE table_schema = %<db>s')
          )
          MysqlDefinition.new(from, @names, modes: modes, folds_case: @folds_case).requalify(sql, to)
        end

        def with_modes(session, modes)
          use_modes(session, modes)
          yield
        ensure
          use_modes(session, COPYING_MODE)
        end

        def template_ref(session, name) = "#{session.quote_name(@template)}.#{session.quote_name(name)}"

        # Views can depend on each other, and nothing tells in which order.
        def create_views(session, name)
          pending = names(session, 'SELECT table_name FROM information_schema.views WHERE table_schema = %<db>s')
          until pending.empty?
            failure = nil
            failed = pending.reject do |view|
              create(session, 'VIEW', view, name)
              true
            rescue StandardError => e
              failure = e
              false
            end
            raise failure if failed.size == pending.size

            pending = failed
          end
        end

        def triggers(session)
          names(session, 'SELECT trigger_name FROM information_schema.triggers WHERE trigger_schema = %<db>s')
        end

        def routines(session)
          session.rows(format(<<~SQL, db: session.quote(@template)))
            SELECT routine_name, routine_type FROM information_schema.routines WHERE routine_schema = %<db>s
          SQL
        end

        def names(session, query) = session.rows(format(query, db: session.quote(@template))).flatten

        def copy_rows(session, tables = @seeded)
          tables.each do |table|
            columns = session.rows(<<~SQL).flatten.map { |column| session.quote_name(column) }.join(', ')
              SELECT column_name FROM information_schema.columns
              WHERE table_schema = #{session.quote(@template)} AND table_name = #{session.quote(table)}
                AND COALESCE(generation_expression, '') = '' ORDER BY ordinal_position
            SQL
            target = session.quote_name(table)
            session.execute("INSERT INTO #{target} (#{columns}) SELECT #{columns} FROM #{template_ref(session, table)}")
          end
        end

        def name_length(name) = name.size

        def database_names(session) = session.rows('SELECT schema_name FROM information_schema.schemata').flatten

        # A definition's own database is the one thing meant to differ between clones.
        def schema_rows(session, database)
          rows = ->(query) { session.rows(format(query, db: session.quote(database))).map { |row| row.map(&:to_s) } }
          (SCHEMA_QUERIES + optional_queries(session)).map(&rows) + DEFINITION_QUERIES.map do |query|
            rows.call(query).map do |*attributes, modes, sql|
              [*attributes, modes, requalify(session, sql, modes, from: database, to: '')]
            end
          end
        end

        def optional_queries(session)
          present = session.rows(<<~SQL)
            SELECT UPPER(table_name), UPPER(column_name) FROM information_schema.columns
            WHERE table_schema = 'information_schema' AND table_name IN ('CHECK_CONSTRAINTS', 'TABLE_CONSTRAINTS')
          SQL
          OPTIONAL_QUERIES.filter_map { |column, query| query if present.include?(column) }
        end

        def tables(session, database = nil) = all_tables(session, database) - MIGRATION_TABLES

        # Views, too, for a type of nil.
        def all_tables(session, database = nil, type: 'BASE TABLE')
          session.rows(<<~SQL).flatten
            SELECT table_name FROM information_schema.tables
            WHERE table_schema = #{database ? session.quote(database) : 'database()'}
              #{"AND table_type = #{session.quote(type)}" if type}
          SQL
        end

        def table_ref(session, table) = session.quote_name(table)
      end
    end
  end
end
