# frozen_string_literal: true

require 'digest'

module FastRspec
  module Isolation
    module Databases
      # A digest of what a PostgreSQL database is apart from its rows. It is taken of the system
      # catalogs themselves, all of them and with every column: whatever a migration or a test can
      # change is in there, also what a later version of PostgreSQL brings. A copy made with TEMPLATE
      # has the same catalogs to the last object id.
      module PostgresqlSignature
        # Statistics, and what is in large objects, which only an administrator may read. Which of them there
        # are counts: no TRUNCATE gets rid of one.
        DATA = %w[pg_statistic pg_statistic_ext_data pg_largeobject].freeze
        # Columns that change with the rows, or when a table is emptied, vacuumed or rewritten.
        VOLATILE = %w[relfilenode reltoastrelid relpages reltuples relallvisible relallfrozen relfrozenxid relminmxid
                      relhasindex relhasrules relhastriggers relhassubclass relispopulated indcheckxmin atthasmissing
                      attmissingval].freeze

        # A schema for temporary tables stays after the session that had some, and a rewritten table
        # gets another TOAST table, which has a type before PostgreSQL 14.
        INTERNAL = "relnamespace IN (SELECT oid FROM pg_namespace WHERE nspname ~ '^pg_(toast|temp)')"
        OF_INTERNAL = "IN (SELECT oid FROM pg_class WHERE #{INTERNAL})".freeze
        IGNORED = {
          'pg_namespace' => "nspname ~ '^pg_(toast_)?temp_'", 'pg_class' => INTERNAL,
          'pg_type' => INTERNAL.sub('rel', 'typ'), 'pg_attribute' => "attrelid #{OF_INTERNAL}",
          'pg_index' => "indrelid #{OF_INTERNAL}",
          'pg_depend' => "objid #{OF_INTERNAL} OR refobjid #{OF_INTERNAL}"
        }.freeze

        LIST = ->(names) { names.map { |name| "'#{name}'" }.join(', ') }
        # With the columns to compare, and the one that says whose row it is. Before PostgreSQL 12 the oid
        # is a system column.
        CATALOGS = <<~SQL.freeze
          SELECT relname, string_agg(quote_ident(attname), ', ' ORDER BY attnum) FILTER (WHERE attname NOT IN (#{LIST.call(VOLATILE)})),
                 (array_agg(attname ORDER BY attname NOT IN ('oid', 'objid'), attnum) FILTER (WHERE atttypid IN (26, 24)))[1]
          FROM pg_class JOIN pg_attribute ON attrelid = pg_class.oid
          WHERE relnamespace = 'pg_catalog'::regnamespace AND relkind = 'r' AND NOT relisshared
            AND (attnum > 0 OR attname = 'oid')
            AND relname NOT IN (#{LIST.call(DATA)}) AND has_table_privilege(pg_class.oid, 'SELECT')
          GROUP BY relname
        SQL
        # Objects below this number came with the server. There are thousands, which hardly anything ever
        # changes, and the transaction that wrote a row last tells as much as the row.
        OWN = 16_384

        # What is said of a database elsewhere: its settings, for everybody and for single roles, and
        # who may do what with it.
        OF_DATABASE = [
          <<~SQL,
            SELECT setrole, unnest(setconfig) FROM pg_db_role_setting JOIN pg_database ON pg_database.oid = setdatabase
            WHERE datname = current_database() ORDER BY 1, 2
          SQL
          <<~SQL
            SELECT grantee, privilege_type, is_grantable FROM pg_database, aclexplode(datacl)
            WHERE datname = current_database() ORDER BY 1, 2, 3
          SQL
        ].freeze

        # Before PostgreSQL 11 there is no hash of 64 bits that gives the same on every run.
        HASHES = "SELECT CASE WHEN current_setting('server_version_num')::int >= 110000 " \
                 "THEN 'hashtextextended(%s, 0)' ELSE '(''x'' || md5(%s))::bit(64)::bigint' END"

        # `contents` are tables and views whose rows count as well. Added up on the server, in any order: the
        # catalogs of a big schema are megabytes.
        def self.of(session, contents)
          hash = session.rows(HASHES).first.first
          catalogs = session.rows(CATALOGS).map do |name, columns, owner|
            condition = " WHERE NOT (#{IGNORED[name]})" if IGNORED.key?(name)
            content = format(hash, "ROW(#{columns})::text")
            "SELECT '#{name}', COUNT(*), SUM(CASE WHEN #{owner}::oid >= #{OWN} THEN #{content} " \
              "ELSE xmin::text::bigint END) FROM #{name}#{condition}"
          end
          rows = contents.map do |table|
            "SELECT #{session.quote(table)}, COUNT(*), SUM(#{format(hash, 't::text')}) FROM #{table} t"
          end
          sums = session.rows((catalogs + rows).join(' UNION ALL ')).map { |row| row.map(&:to_s) }.sort
          Digest::SHA256.hexdigest([sums, *OF_DATABASE.map { |query| session.rows(query) }].inspect)
        end
      end
    end
  end
end
