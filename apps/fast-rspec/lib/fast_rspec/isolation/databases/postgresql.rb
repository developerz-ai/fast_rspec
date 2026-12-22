# frozen_string_literal: true

require 'fast_rspec/isolation/databases/postgresql_signature'
require 'fast_rspec/isolation/databases/server_engine'

module FastRspec
  module Isolation
    module Databases
      # Clones with CREATE DATABASE ... TEMPLATE, a file-level copy that brings data along. The mark is
      # the comment on the database. It says whose copy this is and which database it was written for,
      # then what the template was like, and the copy itself: as long as neither has changed, the copy
      # can be used again.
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
        # Quoted, as dots may be part of either.
        NAME = "quote_ident(nspname) || '.' || quote_ident(relname)"
        # Without those an extension owns, whose rows are its own business.
        TABLES = <<~SQL.freeze
          SELECT #{NAME} FROM pg_class JOIN pg_namespace ON pg_namespace.oid = relnamespace
          WHERE relkind = 'r' AND nspname #{USER_SCHEMA}
            AND NOT EXISTS (
              SELECT 1 FROM pg_depend WHERE classid = 'pg_class'::regclass AND objid = pg_class.oid AND deptype = 'e'
            )
        SQL

        OF_SEQUENCES = <<~SQL.freeze
          FROM pg_class JOIN pg_namespace ON pg_namespace.oid = relnamespace
          WHERE CASE relkind WHEN 'S' THEN has_sequence_privilege(pg_class.oid, 'SELECT') END AND nspname #{USER_SCHEMA}
        SQL
        # Those that a column owns, which takes its ids from there.
        OWNED = "EXISTS (SELECT 1 FROM pg_depend WHERE classid = 'pg_class'::regclass AND objid = pg_class.oid " \
                "AND refclassid = 'pg_class'::regclass AND deptype IN ('a', 'i'))"

        class << self
          # libpq takes it from PGDATABASE, or it is the user's name.
          def default_name(connector)
            connector.session(nil) { |session| session.rows('SELECT current_database()').first.first }
          end

          # The moment the server started, to the microsecond.
          def server_id(session) = session.rows('SELECT EXTRACT(EPOCH FROM pg_postmaster_start_time())::text').first

          # A dump takes the comment along, but neither the id nor, to another server, the cluster's.
          def sign(session, database, label, *state)
            id = session.rows("SELECT oid FROM pg_database WHERE datname = #{session.quote(database)}").first.first
            mark = [label, "database #{id} of #{cluster(session)}", *state].join("\n")
            session.execute("COMMENT ON DATABASE #{session.quote_name(database)} IS #{session.quote(mark)}")
          end

          def cluster(session)
            session.rows('SELECT system_identifier FROM pg_control_system()').first.first if version(session) >= 90_600
          end

          def version(session) = session.rows('SHOW server_version_num').first.first.to_i
        end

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

        # By name of the database; nil for one without a mark of its own. One that belongs to a role whose
        # rights the user does not have is as good as somebody else's: it could not be dropped.
        def marks(session, name = nil)
          @cluster ||= self.class.cluster(session).to_s
          condition = " WHERE datname = #{session.quote(name)}" if name
          session.rows(<<~SQL).to_h { |database, id, mark| [database, (mark if made_for?(id, mark))] }
            SELECT datname, oid, CASE WHEN pg_has_role(datdba, 'USAGE') THEN shobj_description(oid, 'pg_database') END
            FROM pg_database#{condition}
          SQL
        end

        def made_for?(id, mark) = mark.to_s.lines(chomp: true)[1] == "database #{id} of #{@cluster}"

        def study(session)
          @role = session.rows('SELECT current_user').first.first
          @signature = signature(session)
          @counters = counters(session)
        end

        def signature(session)
          PostgresqlSignature.of(session, session.rows("#{TABLES} AND relname #{MIGRATIONS}").flatten)
        end

        def sign(session, database, name, state)
          self.class.sign(session, database, label(name), @signature, state)
        end

        def current?(name, _id) = session(name) { |session| unchanged?(session, name) }

        def unchanged?(session, name)
          own_mark(session, name).lines(chomp: true).last(2) == [@signature, signature(session)]
        end

        # Purging cannot bring back rows the template holds (seeds, reference data): that takes a new clone.
        def reset(name)
          return false if @seeded.any? || !@marks[name].to_s.include?(@signature)

          session(name) do |session|
            next false unless unchanged?(session, name)

            truncate(session, tables_with_files(session))
            restart(session)
            true
          end
        rescue Error
          raise
        rescue StandardError => e
          # A new one waits for no other session, and minds neither a trigger that forbids to empty its
          # table nor one that belongs to another role.
          Isolation.debug("#{name} is made anew: #{e.message.lines.first.chomp}")
          false
        end

        # Under a name that says whose it is until it has its mark. A run that is killed while the server
        # copies would leave a database that nobody could tell from others, for the next to avoid.
        def recreate(name)
          unfinished = "fast_rspec_unfinished_#{Digest::SHA256.hexdigest([@role, @template, name].inspect)[0, 24]}"
          obstacle = alter do |session|
            own_mark(session, name)
            [name, unfinished].each { |old| drop(session, old) }
            clone(session, unfinished, name)
          end
          obstacle ||= empty(unfinished) unless @rows
          load_schema(unfinished, name, obstacle) if obstacle
          finished = alter do |session|
            session.execute("ALTER DATABASE #{session.quote_name(unfinished)} RENAME TO #{session.quote_name(name)}")
            true
          end
        ensure
          clear(unfinished) unless finished
        end

        def alter(&) = see_through { session(MAINTENANCE, &) }

        def clear(unfinished)
          alter { |session| drop(session, unfinished) }
        rescue StandardError => e
          Isolation.debug("#{unfinished} stays until the next run: #{e.message}")
        end

        # A killed worker's session may still be on it. PostgreSQL 13 and later can end it in the same go.
        def drop(session, name)
          if self.class.version(session) >= 130_000
            force = ' WITH (FORCE)'
          else
            session.rows('SELECT pg_terminate_backend(pid) FROM pg_stat_activity ' \
                         "WHERE datname = #{session.quote(name)}")
          end
          session.execute("DROP DATABASE IF EXISTS #{session.quote_name(name)}#{force}")
        end

        # Returns why it cannot be done. PostgreSQL gives sessions on the template five seconds to leave
        # before it refuses.
        def clone(session, unfinished, name)
          target, template = [unfinished, @template].map { |database| session.quote_name(database) }
          begin
            session.execute("CREATE DATABASE #{target} TEMPLATE #{template}#{copy_strategy(session)}")
          rescue StandardError => e
            return obstacle_to_clone(session, name, e)
          end
          sign(session, unfinished, name, @signature)
          configure(session, unfinished)
          nil
        end

        def configure(session, unfinished)
          target = session.quote_name(unfinished)
          copy_grants(session, target)
          copy_settings(session, target)
        end

        def obstacle_to_clone(session, name, error)
          if error.message.match?(BUSY)
            return 'another session is connected to it. Close it (psql, a database browser, a server running in the ' \
                   'test environment)'
          end
          raise error unless error.message.match?(FORBIDDEN)

          may_create = session.rows('SELECT rolcreatedb OR rolsuper FROM pg_roles WHERE rolname = current_user')
          raise Error, "#{forbidden(name)}\n  #{error.message.lines.first.chomp}" unless may_create.first.first

          'it belongs to another role, and PostgreSQL lets only the owner copy it. ' \
            "Make #{@role} its owner (ALTER DATABASE ... OWNER TO)"
        end

        # All tables: one may be empty and its sequence not at the start. Returns why it cannot be done.
        def empty(unfinished)
          session(unfinished) do |session|
            truncate(session, tables(session))
            restart(session)
          end
          nil
        rescue StandardError => e
          "its tables cannot be emptied (#{e.message.lines.first.chomp})"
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
          return if self.class.version(session) < 150_000

          size = session.rows("SELECT pg_database_size(#{session.quote(@template)})").first.first
          ' STRATEGY FILE_COPY' if size > COPY_FILES_ABOVE
        end

        # A schema file holds none of the template's rows, so a template with rows cannot be replaced by it.
        # Where its tables go may be a setting of the database, which comes first.
        def load_schema(unfinished, name, obstacle)
          Isolation.debug("#{name} is made from the schema file, as #{@template} cannot be copied: #{obstacle}")
          loaded = @seeded.empty? && @connector.load_schema(unfinished) do
            alter { |session| configure(session, unfinished) }
          end
          unless loaded
            raise Error, "cannot clone #{@template}: #{obstacle}. If workers can share this database, say " \
                         '`database_tasks: false` in database.yml, or FAST_RSPEC_DISABLE=databases for all.'
          end

          session(unfinished) do |session|
            restart(session)
            sign(session, unfinished, name, signature(session))
          end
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

        # By name of the sequence, where it is and whether it has given that number.
        def counters(session)
          queries = session.rows("SELECT #{NAME} #{OF_SEQUENCES}").flatten.map do |name|
            "SELECT #{session.quote(name)}, last_value::text, is_called::text FROM #{name}"
          end
          queries.empty? ? {} : session.rows(queries.join(' UNION ALL ')).to_h { |name, *state| [name, state] }
        end

        # The last number that each has given, if any. There is one for every table, and to read them like
        # the template's takes three times as long.
        def last_numbers(session)
          if self.class.version(session) < 100_000
            return counters(session).transform_values { |last, called| last if called == 'true' }
          end

          session.rows("SELECT #{NAME}, pg_sequence_last_value(pg_class.oid)::text AS last #{OF_SEQUENCES}").to_h
        end

        # Ids go on as in a serial run, where the template does. Without its rows they start over, as in the
        # databases that Rails makes. TRUNCATE sees to neither the sequence of a table that no row got
        # into, nor that of a partitioned one.
        def restart(session)
          present = last_numbers(session)
          owned = @rows ? [] : session.rows("SELECT #{NAME} #{OF_SEQUENCES} AND #{OWNED}").flatten
          (owned & present.compact.keys).each { |name| session.execute("ALTER SEQUENCE #{name} RESTART") }
          @counters.except(*owned).each do |name, (last, called)|
            next if !present.key?(name) || (called == 'true' ? present[name] == last : !present[name] && last == '1')

            session.rows("SELECT setval(#{session.quote(name)}, #{last}, #{called})")
          end
        end

        def versions(session)
          tables = session.rows("#{TABLES} AND relname IN ('schema_migrations', 'schema_info')").flatten
          tables.flat_map { |table| session.rows("SELECT '#{table}', t::text FROM #{table} t") }
        end

        def columns(session)
          session.rows("SELECT table_schema || '.' || table_name, column_name FROM information_schema.columns " \
                       "JOIN pg_namespace ON nspname = table_schema WHERE nspname #{USER_SCHEMA}")
        end
      end
    end
  end
end
