# frozen_string_literal: true

require 'fast_rspec/isolation/databases/server_engine'

module FastRspec
  module Isolation
    module Databases
      # Clones with CREATE DATABASE ... TEMPLATE, a file-level copy that brings data along.
      class Postgresql < ServerEngine
        MAX_NAME = 63
        NAME_UNIT = 'bytes'
        # Always present, and the one database it is safe to create others from.
        MAINTENANCE = 'postgres'
        USER_SCHEMA = "NOT IN ('pg_catalog', 'information_schema') AND nspname NOT LIKE 'pg\\_%'"
        COPY_FILES_ABOVE = 100 * 1024 * 1024 # bytes; measured, see docs/benchmarks.md

        NOT_MIGRATIONS = "relname NOT IN ('schema_migrations', 'ar_internal_metadata', 'schema_info')"
        # Without those an extension owns, whose rows are its own business. Names come quoted, as
        # dots may be part of them.
        TABLES = <<~SQL.freeze
          SELECT quote_ident(nspname) || '.' || quote_ident(relname) FROM pg_class JOIN pg_namespace ON pg_namespace.oid = relnamespace
          WHERE relkind = 'r' AND nspname #{USER_SCHEMA}
            AND NOT EXISTS (
              SELECT 1 FROM pg_depend WHERE classid = 'pg_class'::regclass AND objid = pg_class.oid AND deptype = 'e'
            )
        SQL

        OF_DATABASE = 'JOIN pg_database ON pg_database.oid = setdatabase WHERE setrole = 0 AND datname ='

        SCHEMA_QUERIES = [
          <<~SQL,
            SELECT nspname, relname, relkind, attname, format_type(atttypid, atttypmod), attnotnull,
                   attidentity, attgenerated, pg_get_expr(adbin, adrelid)
            FROM pg_attribute
            JOIN pg_class ON pg_class.oid = attrelid JOIN pg_namespace ON pg_namespace.oid = relnamespace
            LEFT JOIN pg_attrdef ON adrelid = attrelid AND adnum = attnum
            WHERE attnum > 0 AND NOT attisdropped AND relkind IN ('r', 'p', 'v', 'm', 'f', 'S') AND nspname #{USER_SCHEMA}
          SQL
          "SELECT indexdef FROM pg_indexes JOIN pg_namespace ON nspname = schemaname WHERE nspname #{USER_SCHEMA}",
          <<~SQL,
            SELECT nspname, conrelid::regclass::text, conname, pg_get_constraintdef(pg_constraint.oid)
            FROM pg_constraint JOIN pg_namespace ON pg_namespace.oid = connamespace WHERE nspname #{USER_SCHEMA}
          SQL
          <<~SQL,
            SELECT nspname, relname, pg_get_viewdef(pg_class.oid)
            FROM pg_class JOIN pg_namespace ON pg_namespace.oid = relnamespace
            WHERE relkind IN ('v', 'm') AND nspname #{USER_SCHEMA}
          SQL
          'SELECT pg_get_triggerdef(oid) FROM pg_trigger WHERE NOT tgisinternal',
          <<~SQL,
            SELECT nspname, proname, pg_get_function_identity_arguments(pg_proc.oid), prosrc
            FROM pg_proc JOIN pg_namespace ON pg_namespace.oid = pronamespace WHERE nspname #{USER_SCHEMA}
          SQL
          'SELECT enumtypid::regtype::text, enumlabel, enumsortorder FROM pg_enum',
          'SELECT extname, extversion FROM pg_extension',
          'SELECT seqrelid::regclass::text, seqtypid, seqstart, seqincrement, seqmax, seqmin, seqcache, seqcycle ' \
          'FROM pg_sequence',
          "SELECT unnest(setconfig) FROM pg_db_role_setting #{OF_DATABASE} current_database()"
        ].freeze

        private

        # Purging cannot bring back rows the template holds (seeds, reference data): that takes a new clone.
        def reset(name)
          return false if @seeded.any? || !@existing.include?(name)

          @connector.session(name) do |session|
            next false unless signature(session, name) == @signature

            truncate(session, used_tables(session))
            true
          end
        end

        def recreate(name)
          cloned = @connector.session(MAINTENANCE) do |session|
            target = session.quote_name(name)
            # A killed worker's session may still be on the old clone (FORCE needs PostgreSQL 13).
            force = server_version(session) >= 130_000 ? ' WITH (FORCE)' : ''
            session.execute("DROP DATABASE IF EXISTS #{target}#{force}")
            clone(session, target).tap { |done| copy_settings(session, target) if done }
          end
          return load_schema(name) unless cloned

          # All of them: a table may be empty and its sequence not at the start.
          @connector.session(name) { |session| truncate(session, tables(session)) } unless @rows
        end

        # PostgreSQL gives sessions on the template five seconds to leave before it refuses.
        def clone(session, target)
          template = session.quote_name(@template)
          session.execute("CREATE DATABASE #{target} TEMPLATE #{template}#{copy_strategy(session)}")
          true
        rescue StandardError => e
          raise unless e.message.match?(/ObjectInUse|being accessed by other users/)

          false
        end

        # What ALTER DATABASE ... SET says is kept outside of the database. The session is over after
        # this, so it may take on the settings: written out, some would need quotes and some none.
        def copy_settings(session, target)
          query = "SELECT unnest(setconfig) FROM pg_db_role_setting #{OF_DATABASE} #{session.quote(@template)}"
          session.rows(query).flatten.each do |setting|
            name, value = setting.split('=', 2)
            session.rows("SELECT set_config(#{session.quote(name)}, #{session.quote(value)}, false)")
            session.execute("ALTER DATABASE #{target} SET #{name} FROM CURRENT")
          rescue StandardError => e
            Isolation.debug("#{target} goes without #{setting}: #{e.message}") # a superuser's
          end
        end

        # PostgreSQL 15 copies block by block through its log by default. That is quicker for a
        # schema with little data, but a big template is better copied as files.
        def copy_strategy(session)
          return if server_version(session) < 150_000

          size = session.rows("SELECT pg_database_size(#{session.quote(@template)})").first.first
          ' STRATEGY FILE_COPY' if size > COPY_FILES_ABOVE
        end

        def server_version(session) = session.rows('SHOW server_version_num').first.first.to_i

        # A schema file holds none of the template's rows, so a template with rows cannot be replaced by it.
        def load_schema(name)
          Isolation.debug("#{@template} is in use by another session; loading the schema into #{name}")
          return if @seeded.empty? && @connector.load_schema(name)

          raise Error, "cannot clone #{@template}: another session is connected to it. Close it (psql, a database " \
                       'browser, a server running in the test environment) or disable the isolation with ' \
                       'FAST_RSPEC_DISABLE=databases.'
        end

        def name_length(name) = name.bytesize

        def database_names(session) = session.rows('SELECT datname FROM pg_database').flatten

        # Digested on the server: a big schema's catalog is megabytes of rows. The empty search
        # path makes PostgreSQL print every name in full, whatever the connection's settings.
        def schema_rows(session, _database)
          previous = session.rows('SHOW search_path').flatten.first
          session.execute("SET search_path = ''")
          SCHEMA_QUERIES.map do |query|
            session.rows("SELECT md5(string_agg(t::text, ',' ORDER BY t::text)) FROM (#{query}) t").flatten
          end
        ensure
          session.execute("SET search_path = #{previous}") if previous && !previous.empty?
        end

        # As "schema"."table"; partitions count by themselves.
        def tables(session) = session.rows("#{TABLES} AND #{NOT_MIGRATIONS}").flatten

        # A table's file is empty from a TRUNCATE until the next insert. The tables that reference
        # a used one are included because TRUNCATE insists on having them named.
        def used_tables(session)
          session.rows(<<~SQL).flatten
            WITH RECURSIVE used(oid) AS (
              SELECT pg_class.oid FROM pg_class JOIN pg_namespace ON pg_namespace.oid = relnamespace
              WHERE relkind = 'r' AND pg_relation_size(pg_class.oid) > 0 AND nspname #{USER_SCHEMA} AND #{NOT_MIGRATIONS}
              UNION SELECT conrelid FROM pg_constraint JOIN used ON confrelid = used.oid WHERE contype = 'f'
            )
            #{TABLES} AND pg_class.oid IN (SELECT oid FROM used)
          SQL
        end

        def table_ref(_session, table) = table

        def truncate(session, tables)
          return if tables.empty?

          session.execute("TRUNCATE #{tables.join(', ')} RESTART IDENTITY")
        end
      end
    end
  end
end
