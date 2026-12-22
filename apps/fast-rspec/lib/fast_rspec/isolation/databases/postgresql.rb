# frozen_string_literal: true

require 'fast_rspec/isolation/databases/postgresql_signature'
require 'fast_rspec/isolation/databases/server_engine'

module FastRspec
  module Isolation
    module Databases
      # Clones with CREATE DATABASE ... TEMPLATE, a file-level copy that brings data along. The mark is
      # the comment on the database. After whose copy it is, it says what the template was like, and
      # the copy itself: as long as neither has changed, the copy can be used again.
      class Postgresql < ServerEngine
        MAX_NAME = 63
        NAME_UNIT = 'bytes'
        NEEDED = 'databases'
        BUSY = /LockNotAvailable|ObjectInUse|being accessed by other users/
        # Always present, and the one database it is safe to create others from.
        MAINTENANCE = 'postgres'
        USER_SCHEMA = "NOT IN ('pg_catalog', 'information_schema') AND nspname NOT LIKE 'pg\\_%'"
        COPY_FILES_ABOVE = 100 * 1024 * 1024 # bytes; measured, see docs/benchmarks.md

        MIGRATIONS = "IN ('schema_migrations', 'ar_internal_metadata', 'schema_info')"
        # Without those an extension owns, whose rows are its own business. Names come quoted, as
        # dots may be part of them.
        TABLES = <<~SQL.freeze
          SELECT quote_ident(nspname) || '.' || quote_ident(relname) FROM pg_class JOIN pg_namespace ON pg_namespace.oid = relnamespace
          WHERE relkind = 'r' AND nspname #{USER_SCHEMA}
            AND NOT EXISTS (
              SELECT 1 FROM pg_depend WHERE classid = 'pg_class'::regclass AND objid = pg_class.oid AND deptype = 'e'
            )
        SQL

        # Ends whatever sessions are left on a clone, those of a killed worker or a forgotten console.
        def provision(id)
          name = place(name(id))
          explaining(name) { reset(name) || recreate(name) }
        end

        private

        # The empty search path makes PostgreSQL print every name in full, whatever the settings.
        def settle(session)
          session.execute("SET lock_timeout = '#{PATIENCE}s'")
          session.execute("SET search_path = ''")
        end

        # The moment the server started, to the microsecond.
        def server_id(session) = session.rows('SELECT EXTRACT(EPOCH FROM pg_postmaster_start_time())::text').first

        # By name of the database; nil for one without a comment.
        def marks(session, name = nil)
          condition = " WHERE datname = #{session.quote(name)}" if name
          session.rows("SELECT datname, shobj_description(oid, 'pg_database') FROM pg_database#{condition}").to_h
        end

        def study(session) = @signature = signature(session)

        def signature(session)
          PostgresqlSignature.of(session, session.rows("#{TABLES} AND relname #{MIGRATIONS}").flatten)
        end

        def mark(name, state) = [label(name), @signature, state].join("\n")

        def current?(name, _id) = session(name) { |session| unchanged?(session, name) }

        def unchanged?(session, name) = own_mark(session, name) == mark(name, signature(session))

        # Purging cannot bring back rows the template holds (seeds, reference data): that takes a new clone.
        def reset(name)
          return false if @seeded.any? || !@marks[name].to_s.include?(@signature)

          session(name) do |session|
            next false unless unchanged?(session, name)

            truncate(session, tables_with_files(session))
            true
          end
        rescue StandardError => e
          raise unless e.message.match?(BUSY)

          false # a new clone does not wait
        end

        # Under a name that says whose it is until it has its mark. A run that is interrupted while the
        # server copies would leave a database that nobody could tell from others, for the next to avoid.
        def recreate(name)
          unfinished = "fast_rspec_unfinished_#{Digest::SHA256.hexdigest([@template, name].inspect)[0, 24]}"
          cloned = session(MAINTENANCE) do |session|
            own_mark(session, name)
            [name, unfinished].each { |old| drop(session, old) }
            clone(session, unfinished, name)
          end
          load_schema(unfinished, name) unless cloned
          # All of them: a table may be empty and its sequence not at the start.
          session(unfinished) { |session| truncate(session, tables(session)) } if cloned && !@rows
          session(MAINTENANCE) do |session|
            session.execute("ALTER DATABASE #{session.quote_name(unfinished)} RENAME TO #{session.quote_name(name)}")
          end
        end

        # A killed worker's session may still be on it (FORCE needs PostgreSQL 13).
        def drop(session, name)
          force = server_version(session) >= 130_000 ? ' WITH (FORCE)' : ''
          session.execute("DROP DATABASE IF EXISTS #{session.quote_name(name)}#{force}")
        end

        # PostgreSQL gives sessions on the template five seconds to leave before it refuses.
        def clone(session, unfinished, name)
          target, template = [unfinished, @template].map { |database| session.quote_name(database) }
          session.execute("CREATE DATABASE #{target} TEMPLATE #{template}#{copy_strategy(session)}")
          sign(session, unfinished, mark(name, @signature))
          copy_grants(session, target)
          copy_settings(session, target)
          true
        rescue StandardError => e
          raise unless e.message.match?(BUSY)

          false
        end

        def sign(session, database, mark = label(database))
          session.execute("COMMENT ON DATABASE #{session.quote_name(database)} IS #{session.quote(mark)}")
        end

        # Who may do what with the database, where that is not left at the default.
        def copy_grants(session, target)
          grants = session.rows(<<~SQL)
            SELECT CASE grantee WHEN 0 THEN 'PUBLIC' ELSE quote_ident(pg_get_userbyid(grantee)) END, privilege_type,
                   CASE WHEN is_grantable THEN ' WITH GRANT OPTION' END
            FROM pg_database, aclexplode(datacl) WHERE datname = #{session.quote(@template)}
          SQL
          session.execute("REVOKE ALL ON DATABASE #{target} FROM PUBLIC") if grants.any?
          grants.each do |role, right, option|
            session.execute("GRANT #{right} ON DATABASE #{target} TO #{role}#{option}")
          end
        end

        # What ALTER DATABASE ... SET says, and ALTER ROLE ... IN DATABASE. The session is over after
        # this, so it may take on the settings: written out, some would need quotes and some none.
        def copy_settings(session, target)
          settings = session.rows(<<~SQL)
            SELECT CASE setrole WHEN 0 THEN '' ELSE 'ROLE ' || quote_ident(pg_get_userbyid(setrole)) || ' IN ' END,
                   unnest(setconfig)
            FROM pg_db_role_setting JOIN pg_database ON pg_database.oid = setdatabase
            WHERE datname = #{session.quote(@template)}
          SQL
          settings.each do |role, setting|
            name, value = setting.split('=', 2)
            session.rows("SELECT set_config(#{session.quote(name)}, #{session.quote(value)}, false)")
            session.execute("ALTER #{role}DATABASE #{target} SET #{name} FROM CURRENT")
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
        def load_schema(unfinished, name)
          Isolation.debug("#{@template} is in use by another session; loading the schema into #{name}")
          unless @seeded.empty? && @connector.load_schema(unfinished)
            raise Error, "cannot clone #{@template}: another session is connected to it. Close it (psql, a database " \
                         'browser, a server running in the test environment). If workers can share this database, ' \
                         'say `database_tasks: false` in database.yml, or FAST_RSPEC_DISABLE=databases for all.'
          end

          session(unfinished) { |session| sign(session, unfinished, mark(name, signature(session))) }
        end

        def name_length(name) = name.bytesize

        # As "schema"."table"; partitions count by themselves.
        def tables(session) = session.rows("#{TABLES} AND relname NOT #{MIGRATIONS}").flatten

        # A table's file is empty from a TRUNCATE until the next insert. The tables that reference
        # a used one are included because TRUNCATE insists on having them named.
        def tables_with_files(session)
          session.rows(<<~SQL).flatten
            WITH RECURSIVE used(oid) AS (
              SELECT pg_class.oid FROM pg_class JOIN pg_namespace ON pg_namespace.oid = relnamespace
              WHERE relkind = 'r' AND pg_relation_size(pg_class.oid) > 0 AND nspname #{USER_SCHEMA}
                AND relname NOT #{MIGRATIONS}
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

        def shape(session)
          versions = session.rows("#{TABLES} AND relname IN ('schema_migrations', 'schema_info')").flatten
          columns = "SELECT table_schema || '.' || table_name, column_name FROM information_schema.columns " \
                    "JOIN pg_namespace ON nspname = table_schema WHERE nspname #{USER_SCHEMA}"
          queries = [columns, *versions.map { |table| "SELECT '#{table}', t::text FROM #{table} t" }]
          queries.flat_map { |query| session.rows(query) }
        end
      end
    end
  end
end
