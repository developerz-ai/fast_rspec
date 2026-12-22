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
        # Statistics and large objects, which are data.
        DATA = %w[pg_statistic pg_statistic_ext_data pg_largeobject pg_largeobject_metadata].freeze
        # Columns that change with the rows, or when a table is emptied, vacuumed or rewritten.
        VOLATILE = %w[relfilenode reltoastrelid relpages reltuples relallvisible relallfrozen relfrozenxid relminmxid
                      relhasindex relhasrules relhastriggers relhassubclass relispopulated indcheckxmin atthasmissing
                      attmissingval].freeze

        # A schema for temporary tables stays after the session that had some, and a rewritten table
        # gets another TOAST table.
        INTERNAL = "relnamespace IN (SELECT oid FROM pg_namespace WHERE nspname ~ '^pg_(toast|temp)')"
        OF_INTERNAL = "IN (SELECT oid FROM pg_class WHERE #{INTERNAL})".freeze
        IGNORED = {
          'pg_namespace' => "nspname ~ '^pg_(toast_)?temp_'", 'pg_class' => INTERNAL,
          'pg_type' => INTERNAL.sub('rel', 'typ'), 'pg_attribute' => "attrelid #{OF_INTERNAL}",
          'pg_index' => "indrelid #{OF_INTERNAL}", 'pg_depend' => "objid #{OF_INTERNAL}"
        }.freeze

        LIST = ->(names) { names.map { |name| "'#{name}'" }.join(', ') }
        CATALOGS = <<~SQL.freeze
          SELECT relname, string_agg(quote_ident(attname), ', ' ORDER BY attnum)
          FROM pg_class JOIN pg_attribute ON attrelid = pg_class.oid
          WHERE relnamespace = 'pg_catalog'::regnamespace AND relkind = 'r' AND NOT relisshared AND attnum > 0
            AND relname NOT IN (#{LIST.call(DATA)}) AND attname NOT IN (#{LIST.call(VOLATILE)})
            AND has_table_privilege(pg_class.oid, 'SELECT')
          GROUP BY relname
        SQL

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

        # `migrations` are tables whose rows count as well.
        def self.of(session, migrations)
          catalogs = session.rows(CATALOGS).map do |name, columns|
            condition = " WHERE NOT (#{IGNORED[name]})" if IGNORED.key?(name)
            [name, "SELECT #{columns} FROM #{name}#{condition}"]
          end
          sources = catalogs + migrations.map { |table| [table, "SELECT * FROM #{table}"] }
          # Added up on the server, in any order: the catalogs of a big schema are megabytes.
          sums = sources.map do |name, query|
            "SELECT #{session.quote(name)}, COUNT(*), SUM(hashtextextended(t::text, 0)) FROM (#{query}) t"
          end
          digests = session.rows(sums.join(' UNION ALL ')).map { |row| row.map(&:to_s) }.sort
          Digest::SHA256.hexdigest([digests, *OF_DATABASE.map { |query| session.rows(query) }].inspect)
        end
      end
    end
  end
end
