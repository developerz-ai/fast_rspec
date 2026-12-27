# frozen_string_literal: true

module DatabaseCleaner
  # Finds the tables worth cleaning, for every SQL adapter. Emptying a table costs milliseconds
  # even when it is empty, and a test rarely writes to more than a few.
  module TableUsage
    # SQLite allows 500 SELECTs in a compound one.
    UNION_LIMIT = 500

    # PostgreSQL: a table's file is empty from a TRUNCATE until the first insert, even one that is rolled
    # back. Asking for its size is cheaper than a SELECT per table, which must all be planned. A
    # partitioned table has no file of its own: it is used when one of its partitions is. Before PostgreSQL 17 it is
    # an error to ask for a sequence that one may not use.
    used = <<~SQL
      WITH RECURSIVE used(oid) AS (
        SELECT oid FROM pg_class
        WHERE relkind = 'r' AND pg_relation_size(oid) > 0 AND relnamespace <> 'pg_catalog'::regnamespace
        UNION
        SELECT refobjid FROM pg_sequence JOIN pg_depend ON objid = seqrelid AND classid = 'pg_class'::regclass
        WHERE deptype IN ('a', 'i') AND CASE WHEN has_sequence_privilege(seqrelid, 'USAGE, SELECT')
          THEN pg_sequence_last_value(seqrelid) END IS NOT NULL
        UNION
        SELECT inhparent FROM pg_inherits JOIN used ON inhrelid = used.oid
      )
      SELECT oid FROM used
    SQL
    # The queries take the tables as `postgresql_list` writes them. The server finds each as it
    # would in a statement, so tables of the same name in two schemas are not mistaken for one.
    given = 'SELECT name, name::regclass::oid AS oid FROM unnest(ARRAY[%<tables>s]::text[]) AS name'
    POSTGRESQL_USED = "SELECT name FROM (#{given}) given WHERE oid IN (#{used})".freeze
    # The used tables among the given ones, plus every table that references them or one of their
    # children, for TRUNCATE insists on having those named as well; what was not given has no name
    # here. The last two columns are the same in every row and describe the used ones together:
    # their size, and whether a DELETE could leave rows behind or do more than empty them, because
    # of row security, rules, triggers, or partitions and inheritance children.
    #
    # `dependents` and the array keep the server's estimate of the costs low. Above a certain one, which a
    # subquery for each row of `named` reached at 75 tables, it compiles the query, for a second or two.
    POSTGRESQL_TRUNCATION_PLAN = <<~SQL.freeze
      WITH RECURSIVE given AS (#{given}),
      direct AS (SELECT oid FROM given WHERE oid IN (#{used})),
      dependents(oid, parent) AS (
        SELECT conrelid, confrelid FROM pg_constraint WHERE contype = 'f'
        UNION ALL SELECT inhrelid, inhparent FROM pg_inherits
      ),
      named(oid) AS (
        SELECT oid FROM direct
        UNION
        SELECT dependents.oid FROM named JOIN dependents ON parent = named.oid
      ),
      contents AS (
        SELECT SUM(pg_relation_size(oid))::bigint AS bytes, BOOL_OR(relrowsecurity OR relhasrules OR relhassubclass OR EXISTS (
          SELECT 1 FROM pg_trigger WHERE tgrelid = pg_class.oid AND NOT tgisinternal
        )) AS guarded
        FROM direct JOIN pg_class USING (oid)
      )
      SELECT given.name, listed.oid IN (SELECT oid FROM direct), bytes, guarded
      FROM unnest(ARRAY(SELECT oid FROM named)) AS listed(oid) LEFT JOIN given USING (oid) CROSS JOIN contents
    SQL

    # PostgreSQL: whether a DELETE of ours runs triggers of the project's, which a superuser's does not.
    POSTGRESQL_RUNS_TRIGGERS = <<~SQL
      SELECT 1 AS found FROM pg_trigger JOIN pg_roles ON rolname = current_user AND NOT rolsuper
      WHERE NOT tgisinternal AND tgenabled <> 'D' AND tgtype & 8 > 0 LIMIT 1
    SQL

    # MySQL: tables whose ids have moved on, though they may be empty by now.
    MYSQL_USED_IDS = <<~SQL
      SELECT table_name AS name FROM information_schema.tables
      WHERE table_schema = database() AND auto_increment > 1
    SQL
    # MySQL 8 would serve those ids from a cache that is a day old; MariaDB has no such cache.
    MYSQL_FRESH_IDS = 'SET SESSION information_schema_stats_expiry = 0'
    MYSQL_HAS_DELETE_TRIGGERS = <<~SQL
      SELECT 1 AS found FROM information_schema.triggers
      WHERE trigger_schema = database() AND event_manipulation = 'DELETE' LIMIT 1
    SQL

    # SQLite: the same, for tables declared AUTOINCREMENT. The first one creates sqlite_sequence.
    SQLITE_USED_IDS = 'SELECT name FROM sqlite_sequence WHERE seq > 0'
    SQLITE_HAS_IDS = "SELECT 1 AS found FROM sqlite_master WHERE type = 'table' AND name = 'sqlite_sequence'"
    SQLITE_HAS_TRIGGERS = "SELECT 1 AS found FROM sqlite_master WHERE type = 'trigger' LIMIT 1"

    # Quoted identifiers as string literals; the block makes a literal of a string.
    def self.postgresql_list(identifiers, &) = identifiers.uniq.map(&).join(', ')

    # One query naming those of the tables that hold rows. The block gives a table's name as a
    # string literal and as an identifier.
    def self.rows_query(tables)
      tables.map do |table|
        literal, identifier = yield(table)
        "SELECT #{literal} AS name FROM (SELECT 1 AS one) source WHERE EXISTS (SELECT 1 FROM #{identifier})"
      end.join(' UNION ALL ')
    end
  end
end
