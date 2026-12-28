# frozen_string_literal: true

require 'digest'
require 'fast_rspec/isolation/databases/postgresql_sequences'

module FastRspec
  module Isolation
    module Databases
      # Which tables have rows, and how a clone gets rid of those that tests have left there.
      module PostgresqlRows
        include PostgresqlSequences

        MIGRATIONS = "IN ('schema_migrations', 'ar_internal_metadata', 'schema_info')"
        OF_EXTENSION = "EXISTS (SELECT 1 FROM pg_depend WHERE classid = 'pg_class'::regclass " \
                       "AND objid = pg_class.oid AND deptype = 'e')"
        # Without those an extension owns, whose rows are its own business.
        OF_TABLES = <<~SQL.freeze
          FROM pg_class JOIN pg_namespace ON pg_namespace.oid = relnamespace
          WHERE relkind IN ('r', 'p') AND nspname #{USER_SCHEMA} AND NOT #{OF_EXTENSION}
        SQL
        # Partitions count by themselves; the partitioned table has no rows of its own.
        TABLES = "SELECT #{NAME} #{OF_TABLES} AND relkind = 'r'".freeze

        # Not all have rows: what a test has rolled back stays in the file until a VACUUM clears it away.
        HAVING_FILES = <<~SQL.freeze
          FROM pg_class JOIN pg_namespace ON pg_namespace.oid = relnamespace
          WHERE relkind IN ('r', 'm') AND nspname #{USER_SCHEMA} AND pg_relation_size(pg_class.oid) > 0
        SQL

        # The same with all that there is to know for emptying a clone, as the server opens every table to tell: whether
        # it is one of `tables`, and whether such rows take up more than a megabyte. The server's own VACUUM seldom
        # lets it come to that. Only the owner may ask for one.
        TO_CLEAN = <<~SQL.freeze
          SELECT #{NAME} AS table, relkind = 'r' AND relname NOT #{MIGRATIONS} AND NOT #{OF_EXTENSION} AS own,
                 pg_table_size(pg_class.oid) > 1048576 AND pg_has_role(relowner, 'USAGE') AS bloated #{HAVING_FILES}
        SQL

        # What another session has read or changed in a transaction that is still open. The mode is that of the
        # server's own VACUUM and ANALYZE, which are in nobody's way.
        IN_USE = <<~SQL.freeze
          SELECT #{NAME} FROM pg_locks JOIN pg_class ON pg_class.oid = relation
            JOIN pg_namespace ON pg_namespace.oid = relnamespace
          WHERE database = (SELECT oid FROM pg_database WHERE datname = current_database())
            AND pid IS DISTINCT FROM pg_backend_pid() AND mode <> 'ShareUpdateExclusiveLock'
            AND relkind IN ('r', 'm', 'p', 'S') AND nspname #{USER_SCHEMA}
        SQL

        # The app's own for TRUNCATE, by table, each with the word that turns it on again as it was.
        TRIGGERS = <<~SQL.freeze
          SELECT #{NAME} AS table, quote_ident(tgname) AS trigger,
                 CASE tgenabled WHEN 'A' THEN 'ALWAYS ' WHEN 'R' THEN 'REPLICA ' ELSE '' END AS mode
          FROM pg_trigger JOIN pg_class ON pg_class.oid = tgrelid JOIN pg_namespace ON pg_namespace.oid = relnamespace
          WHERE tgtype & 32 > 0 AND tgenabled <> 'D' AND NOT tgisinternal
        SQL
        # Those that hear of it when one of these is turned off, but for an extension's.
        EVENT_TRIGGERS = <<~SQL
          SELECT evtname FROM pg_event_trigger WHERE evtenabled <> 'D' AND evtevent LIKE 'ddl_command%' AND NOT EXISTS (
            SELECT 1 FROM pg_depend
            WHERE classid = 'pg_event_trigger'::regclass AND objid = pg_event_trigger.oid AND deptype = 'e'
          )
        SQL

        # Something of the app's is in the way, which a new copy does not mind.
        class Obstacle < StandardError; end

        private

        # As "schema"."table".
        def tables(session) = session.rows("#{TABLES} AND relname NOT #{MIGRATIONS}").flatten

        # Without those that inherit from it: they are looked at by themselves, unless they are in another database.
        def table_ref(_session, table) = "ONLY #{table}"

        # To look for rows the server has to open a table, which for hundreds of them takes longer than all else.
        def used_tables(session, candidates)
          super(session, candidates & session.rows("SELECT #{NAME} #{HAVING_FILES}").flatten)
        end

        # A digest of the template's rows, or of what a clone has in their place; nil if there are none. Every row
        # tells the transaction that wrote it, in a copy as well, and later ones have higher numbers. So any change
        # shows in the sum or in the count. Rows that a transaction changed which was rolled back are as before.
        def contents(session)
          return if @seeded.empty?

          sums = union(session, @seeded) do |table|
            "SELECT #{session.quote(table)}, COUNT(*)::text, SUM(xmin::text::bigint)::text " \
              "FROM #{table_ref(session, table)}"
          end
          Digest::SHA256.hexdigest(sums.sort.inspect)
        end

        # Leaves the rows that the template has; false if that takes a new copy. Most suites roll back what their
        # tests write, so there is next to nothing to do. A TRUNCATE makes new files for a table and each of its
        # indexes, and in most apps nearly every table refers to a few others.
        def purge(session)
          session.execute('SET row_security = off') # an error then, if there are rows that this user is not shown
          return false unless contents(session) == @contents

          found = session.rows(TO_CLEAN).reject { |table, *| @seeded.include?(table) }
          tables, bloated = [1, 2].map { |column| found.select { |row| row[column] }.map(&:first) }
          used = with_references(session, with_rows(session, tables))
          return false if used.keys.intersect?(@seeded)

          truncate(session, used)
          (bloated - used.keys).each { |table| session.execute("VACUUM #{table}") }
          true
        end

        # `tables` as `with_references` returns them. A trigger could write to another database, or forbid it all, so
        # none is on meanwhile. Where they cannot be turned off, as the table is another role's or an event trigger
        # could do the same, that is an error.
        def truncate(session, tables)
          return if tables.empty?

          triggers = session.rows(TRIGGERS).select { |table, *| tables.key?(table) }
          hears = session.rows(EVENT_TRIGGERS).flatten.first if triggers.any?
          raise Obstacle, "#{hears}, an event trigger, would go off" if hears

          off = triggers.map { |table, trigger, _| "ALTER TABLE #{table} DISABLE TRIGGER #{trigger}" }
          on = triggers.map { |table, trigger, mode| "ALTER TABLE #{table} ENABLE #{mode}TRIGGER #{trigger}" }
          all_or_nothing(session, [*off, "TRUNCATE #{tables.values.join(', ')} RESTART IDENTITY", *on])
        end

        # Sent as one, so that a connection made anew in between cannot go on with the rest.
        def all_or_nothing(session, statements)
          session.execute(['BEGIN', *statements, 'COMMIT'].join('; '))
        rescue StandardError
          session.execute('ROLLBACK')
          raise
        end

        # The tables with those that TRUNCATE insists on, as they refer to one of them, and those that inherit from
        # one, each with the way to name it there. ONLY is for a table with an heir that has to stay as it is: a
        # foreign one, whose rows are in a database that is not ours, or one with rows of the template. Where ONLY
        # is not possible, for a partitioned table and one of TimescaleDB, the server refuses, and nothing is lost.
        def with_references(session, tables)
          return {} if tables.empty?

          session.rows(<<~SQL).to_h
            WITH RECURSIVE heirs(top, heir) AS (
              SELECT inhparent, inhrelid FROM pg_inherits
              UNION SELECT top, inhrelid FROM heirs JOIN pg_inherits ON inhparent = heir
            ), divided(oid) AS (
              SELECT top FROM heirs WHERE heir = ANY (#{oids(session, @seeded)})
                OR heir NOT IN (SELECT pg_class.oid #{OF_TABLES})
            ), emptied(oid) AS (
              SELECT unnest(#{oids(session, tables)})
              UNION SELECT further.oid FROM emptied JOIN (
                SELECT confrelid, conrelid FROM pg_constraint WHERE contype = 'f'
                UNION ALL SELECT top, heir FROM heirs WHERE top NOT IN (SELECT oid FROM divided)
              ) further(because, oid) ON because = emptied.oid
            )
            SELECT #{NAME} AS name,
                   CASE WHEN pg_class.oid IN (SELECT oid FROM divided) THEN 'ONLY ' ELSE '' END || #{NAME} AS target
            #{OF_TABLES} AND pg_class.oid IN (SELECT oid FROM emptied)
          SQL
        end

        def oids(session, tables)
          "ARRAY[#{tables.map { |table| session.quote(table) }.join(', ')}]::regclass[]::oid[]"
        end
      end
    end
  end
end
