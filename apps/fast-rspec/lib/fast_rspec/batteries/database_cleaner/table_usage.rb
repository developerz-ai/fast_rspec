# frozen_string_literal: true

module DatabaseCleaner
  # Finds the tables worth cleaning, for every SQL adapter. Emptying a table costs milliseconds
  # even when it is empty, and a test rarely writes to more than a few.
  module TableUsage
    # SQLite allows 500 SELECTs in a compound one.
    UNION_LIMIT = 500

    # PostgreSQL: a table's file is empty from a TRUNCATE until the first insert, even one that is rolled
    # back. Asking for its size is cheaper than a SELECT per table, which must all be planned. A
    # partitioned table has no file of its own: it is used when one of its partitions is.
    POSTGRESQL_USED = <<~SQL
      WITH RECURSIVE used(oid) AS (
        SELECT oid FROM pg_class
        WHERE relkind = 'r' AND pg_relation_size(oid) > 0 AND relnamespace::regnamespace::name = ANY (current_schemas(false))
        UNION
        SELECT refobjid FROM pg_sequence JOIN pg_depend ON objid = seqrelid AND classid = 'pg_class'::regclass
        WHERE deptype IN ('a', 'i') AND pg_sequence_last_value(seqrelid) IS NOT NULL
        UNION
        SELECT inhparent FROM pg_inherits JOIN used ON inhrelid = used.oid
      )
      SELECT oid FROM used
    SQL
    # The used tables among the given ones, plus every table that references them: TRUNCATE
    # insists on having those named as well. Size and the last column cover a table's partitions
    # and inheritance children too, which a DELETE reaches: whether it could leave rows behind or
    # do more than empty the tables, through row security or triggers of their own.
    POSTGRESQL_TRUNCATION_PLAN = <<~SQL.freeze
      WITH RECURSIVE direct AS (
        SELECT oid FROM (#{POSTGRESQL_USED}) used JOIN pg_class USING (oid) WHERE relname IN (%<names>s)
      ),
      named(oid) AS (
        SELECT oid FROM direct
        UNION SELECT conrelid FROM pg_constraint JOIN named ON confrelid = named.oid WHERE contype = 'f'
      ),
      tree(root, oid) AS (
        SELECT oid, oid FROM named
        UNION SELECT tree.root, inhrelid FROM pg_inherits JOIN tree ON inhparent = tree.oid
      )
      SELECT root.relname, root.oid IN (SELECT oid FROM direct), SUM(pg_relation_size(member.oid))::bigint,
             BOOL_OR(member.relrowsecurity OR EXISTS (
               SELECT 1 FROM pg_trigger WHERE tgrelid = member.oid AND NOT tgisinternal
             ))
      FROM tree JOIN pg_class root ON root.oid = tree.root JOIN pg_class member ON member.oid = tree.oid
      GROUP BY root.oid, root.relname
    SQL

    # MySQL: tables whose ids have moved on, though they may be empty by now.
    MYSQL_USED_IDS = <<~SQL
      SELECT table_name AS name FROM information_schema.tables
      WHERE table_schema = database() AND auto_increment > 1
    SQL
    # MySQL 8 would serve those ids from a cache that is a day old; MariaDB has no such cache.
    MYSQL_FRESH_IDS = 'SET SESSION information_schema_stats_expiry = 0'

    # SQLite: the same, for tables declared AUTOINCREMENT. The first one creates sqlite_sequence.
    SQLITE_USED_IDS = 'SELECT name FROM sqlite_sequence WHERE seq > 0'
    SQLITE_HAS_IDS = "SELECT 1 AS found FROM sqlite_master WHERE type = 'table' AND name = 'sqlite_sequence'"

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
