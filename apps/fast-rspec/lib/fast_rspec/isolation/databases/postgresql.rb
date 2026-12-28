# frozen_string_literal: true

require 'securerandom'
require 'fast_rspec/isolation/databases/postgresql_rows'
require 'fast_rspec/isolation/databases/postgresql_signature'
require 'fast_rspec/isolation/databases/server_engine'

module FastRspec
  module Isolation
    module Databases
      # Clones with CREATE DATABASE ... TEMPLATE, a file-level copy that brings data along. The mark is
      # the comment on the database. It says whose copy this is and which database it was written for,
      # then what the template was like, and the copy itself, and last the template's rows if there were any: as
      # long as neither has changed, the copy can be used again.
      class Postgresql < ServerEngine
        include PostgresqlRows

        MAX_NAME = 63
        NAME_UNIT = 'bytes'
        NEEDED = 'databases'
        BUSY = /LockNotAvailable|ObjectInUse|being accessed by other users/
        # Always present, and the one database it is safe to create others from.
        MAINTENANCE = 'postgres'
        # A clone has it from its creation until it has its mark: a limit of sessions that nobody chooses.
        UNFINISHED_LIMIT = 1_985_010_101
        UNFINISHED = 'unfinished'
        COPY_FILES_ABOVE = 100 * 1024 * 1024 # bytes; measured, see docs/benchmarks.md

        # What this user has other sessions do. Without `track_activities` that is `disabled`.
        BUSY_WITH = "SELECT state, query FROM pg_stat_activity WHERE usename = current_user AND state <> 'idle' " \
                    'AND pid <> pg_backend_pid()'

        # What no TRUNCATE gets rid of: rows of materialized views, and large objects. Every REFRESH writes the
        # view's entry again, and a copy has the template's with its transaction.
        REMAINS = "SELECT oid::text, xmin::text FROM pg_class WHERE relkind = 'm' " \
                  'UNION ALL SELECT oid::text, xmin::text FROM pg_largeobject_metadata ORDER BY 1, 2'
        VIEWS = <<~SQL.freeze
          SELECT #{NAME} FROM pg_class JOIN pg_namespace ON pg_namespace.oid = relnamespace
          WHERE relkind = 'm' AND relispopulated AND has_table_privilege(pg_class.oid, 'SELECT') AND nspname #{USER_SCHEMA} ORDER BY pg_class.oid
        SQL

        # How many more sessions there can be. The second setting of those that keep some back came with PostgreSQL 16.
        ROOM = <<~SQL
          SELECT current_setting('max_connections')::int - current_setting('superuser_reserved_connections')::int
                 - COALESCE((SELECT setting::int FROM pg_settings WHERE name = 'reserved_connections'), 0)
                 - (SELECT COUNT(*) FROM pg_stat_activity WHERE datid IS NOT NULL AND pid <> pg_backend_pid())
        SQL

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

        # The empty search path makes PostgreSQL print every name in full, whatever the settings. A limit that is right
        # for the app's queries may be too short for the copy of a database.
        def settle(session)
          session.execute("SET lock_timeout = '#{PATIENCE}s'; SET statement_timeout = 0; SET search_path = ''")
        end

        # By name of the database; nil for one without a mark of its own. One that belongs to a role whose
        # rights the user does not have is as good as somebody else's: it could not be dropped.
        def marks(session, name = nil)
          @cluster ||= self.class.cluster(session).to_s
          condition = " WHERE datname = #{session.quote(name)}" if name
          rows = session.rows(<<~SQL)
            SELECT datname, oid, datconnlimit = #{UNFINISHED_LIMIT} AS unfinished,
                   CASE WHEN pg_has_role(datdba, 'USAGE') THEN shobj_description(oid, 'pg_database') END AS mark
            FROM pg_database#{condition}
          SQL
          rows.to_h do |database, id, unfinished, mark|
            [database, made_for?(id, mark) ? mark : (UNFINISHED if unfinished)]
          end
        end

        def made_for?(id, mark) = mark.to_s.lines(chomp: true)[1] == "database #{id} of #{@cluster}"

        def room(session) = session.rows(ROOM).first.first.to_i

        def study(session)
          @role = session.rows('SELECT current_user').first.first
          @version = self.class.version(session)
          @signature_query = signature_query(session)
          @signature = signature(session)
          @contents = contents(session)
          @counters = counters(session)
          @counters.merge!(starts(session)) unless @rows
          @remains = session.rows(REMAINS)
        end

        def signature_query(session)
          PostgresqlSignature.query(session, session.rows("#{TABLES} AND relname #{MIGRATIONS}").flatten)
        end

        # An error if one of the migrations' tables is gone.
        def signature(session, query = @signature_query) = PostgresqlSignature.of(session, query)

        # The rows count as well where the template has some. A copy whose rows are deleted before each run needs
        # no word of them, nor does one that the user has named, which is used as it is.
        def sign(session, database, name, state)
          self.class.sign(session, database, label(name), @signature, state, *@contents)
        end

        def current?(name, _id) = usable?(name) { |session| unchanged?(session, *state(session, name)) }

        # What the template was like, what the copy is, and what rows it has.
        def state(session, name) = own_mark(session, name).lines(chomp: true).drop(2)

        def unchanged?(session, template, copy, *) = template == @signature && copy == signature(session)

        # Another worker of this run may have made it. If nobody has, there is nothing to connect to.
        def reset(name)
          usable?(name) do |session|
            state = state(session, name)
            next false unless [nil, state[2]].include?(@contents)
            next false unless unchanged?(session, *state) && session.rows(REMAINS) == @remains
            next false if session.rows(IN_USE).any? || !purge(session)

            restart(session)
            true
          end
        end

        def usable?(name, &)
          session(name, &)
        rescue Error
          raise
        rescue StandardError => e
          # A new one waits for no other session, lacks no table, and minds neither a trigger that forbids to empty
          # its table nor one that belongs to another role.
          Isolation.debug("#{name} is made anew: #{e.message.lines.first.chomp}")
          false
        end

        # Under a name that only this attempt has until it is complete. A run that is killed while the server
        # copies would leave a database that nobody could tell from others, for the next to avoid. The
        # server finishes the copy all the same, maybe after the next run has begun.
        def recreate(name)
          unfinished = "fast_rspec_unfinished_#{SecureRandom.hex(12)}"
          Runs.begin(identity, unfinished)
          obstacle = alter do |session|
            drop(session, name) if own_mark(session, name)
            clone(session, unfinished, name)
          end
          obstacle ||= empty(unfinished) unless @rows
          load_schema(unfinished, name, obstacle) if obstacle
          finished = alter do |session|
            session.execute("ALTER DATABASE #{session.quote_name(unfinished)} RENAME TO #{session.quote_name(name)}")
            true
          end
        ensure
          finished ? Runs.finish(identity, unfinished) : clear([unfinished])
        end

        def alter(&) = see_through { session(MAINTENANCE, &) }

        # Those that are not there may yet come if the server is still at it, which has to be asked first. A name alone
        # proves nothing: without a sign of ours the database is somebody else's, and stays.
        def clear(names)
          alter do |session|
            busy = session.rows(BUSY_WITH)
            there = marks(session)
            names.reject! do |name|
              next if !there.key?(name) && busy.any? { |state, sql| state == 'disabled' || sql.include?(name) }

              drop(session, name) if there[name]
              Runs.finish(identity, name)
              true
            end
          end
        rescue StandardError => e
          Isolation.debug("#{names.join(', ')} left for the next run: #{e.message}")
        end

        # A killed worker's session may still be on it. PostgreSQL 13 and later can end it in the same go.
        def drop(session, name)
          if @version >= 130_000
            force = ' WITH (FORCE)'
          else
            session.rows('SELECT pg_terminate_backend(pid) FROM pg_stat_activity ' \
                         "WHERE datname = #{session.quote(name)}")
          end
          session.execute("DROP DATABASE #{session.quote_name(name)}#{force}")
        end

        # Returns why it cannot be done. PostgreSQL gives sessions on the template five seconds to leave
        # before it refuses.
        def clone(session, unfinished, name)
          target, template = [unfinished, @template].map { |database| session.quote_name(database) }
          begin
            session.execute("CREATE DATABASE #{target} TEMPLATE #{template}#{copy_strategy(session)} " \
                            "CONNECTION LIMIT #{UNFINISHED_LIMIT}")
          rescue StandardError => e
            return obstacle_to_clone(session, name, e)
          end
          sign(session, unfinished, name, @signature)
          session.execute("ALTER DATABASE #{target} CONNECTION LIMIT -1")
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
                   'test environment, one that the suite has opened with the pg gem)'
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
            truncate(session, with_references(session, tables(session)))
            restart(session)
            used_tables(session, session.rows(VIEWS).flatten).each do |view|
              session.execute("REFRESH MATERIALIZED VIEW #{view}")
            end
          end
          nil
        rescue StandardError => e
          way = 'a role that owns them, or ' if e.message.match?(FORBIDDEN)
          "its tables cannot be emptied (#{e.message.lines.first.chomp}), so it takes #{way}a schema file to make " \
            'the copy from'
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
          return if @version < 150_000

          size = session.rows("SELECT pg_database_size(#{session.quote(@template)})").first.first
          ' STRATEGY FILE_COPY' if size > COPY_FILES_ABOVE
        end

        # A schema file holds none of the template's rows, so a template with rows cannot be replaced by it.
        # Where its tables go may be a setting of the database, which comes first.
        def load_schema(unfinished, name, obstacle)
          Isolation.debug("#{name} is made from the schema file, as #{@template} cannot be copied: #{obstacle}")
          loaded = @seeded.empty? && @connector.load_schema(unfinished) do
            alter do |session|
              self.class.sign(session, unfinished, label(name))
              configure(session, unfinished)
            end
          end
          unless loaded
            raise Error, "cannot clone #{@template}: #{obstacle}. If workers can share this database, say " \
                         '`database_tasks: false` in database.yml, or FAST_RSPEC_DISABLE=databases for all.'
          end

          session(unfinished) do |session|
            restart(session)
            # It may lack one of the migrations' tables.
            sign(session, unfinished, name, signature(session, signature_query(session)))
          end
        end

        def name_length(name) = name.bytesize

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
