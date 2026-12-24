# frozen_string_literal: true

require 'fast_rspec/isolation/databases/mysql_definition'
require 'fast_rspec/isolation/databases/mysql_objects'
require 'fast_rspec/isolation/databases/mysql_outside'
require 'fast_rspec/isolation/databases/server_engine'

module FastRspec
  module Isolation
    module Databases
      # MySQL cannot copy a database, so its objects are replayed from SHOW CREATE and its rows copied
      # from one database to the other on the server. Every one of these statements waits for the
      # disk, several times. A clone is therefore brought in line with the template, new or used,
      # rather than made anew: only what differs is dropped and created.
      class Mysql < ServerEngine
        include MysqlOutside

        MAX_NAME = 64
        NAME_UNIT = 'characters'
        NEEDED = 'databases and routines (the mark of a copy is one)'
        BUSY = /Lock wait timeout exceeded/
        # The variable is named in the server's answer in any language.
        BINARY_LOG = /log_bin_trust_function_creators|\b141[89]:/
        MAINTENANCE = nil # a session does not need a database
        # An id of 0 must be copied as it is.
        COPYING_MODE = 'NO_AUTO_VALUE_ON_ZERO'
        MIGRATION_TABLES = %w[schema_migrations ar_internal_metadata schema_info].freeze
        # Kinds that have to be there before the rows, and whose SQL is the server's own.
        BY_SERVER = %w[SEQUENCE TABLE].freeze
        # When the procedure that marks a clone was created, or so it says: a moment that no clock shows any
        # more. One that comes from a dump was created when that was loaded.
        MARKED_AT = 500_000_000
        # MySQL can neither create a database with a mark nor rename one. So a new one has a collation
        # that nobody would choose until it has its mark. One that is empty as well, and that a run was about
        # to make when it was killed, is that run's.
        BLANK = %w[armscii8 armscii8_bin].freeze
        UNFINISHED = 'unfinished'

        class << self
          # MariaDB has no `server_uuid`, and one in a copied data directory is a copy, too.
          def server_id(session)
            names = "'hostname', 'port', 'socket', 'datadir', 'server_uuid'"
            session.rows("SHOW GLOBAL VARIABLES WHERE Variable_name IN (#{names})").map { |row| row.map(&:to_s) }.sort
          end

          def sign(session, database, label)
            session.execute("SET SESSION timestamp = #{MARKED_AT}")
            session.execute("CREATE PROCEDURE #{session.quote_name(database)}.#{MysqlObjects::MARK}() " \
                            "COMMENT #{session.quote(label)} BEGIN END")
          ensure
            session.execute('SET SESSION timestamp = DEFAULT')
          end
        end

        # Rows that are quicker deleted than a table is truncated, which takes several writes to disk.
        FEW = 1000

        # Tells the user of SQL that cannot be cloned now, not in every worker.
        def claim(...)
          super
          objects(0) unless user_name(0)
          mention_what_is_outside
        end

        # Leaves what the clone and the template have in common.
        def provision(id)
          at(id) do |name|
            see_through { create_database(name) }
            session(name) { |session| @missing = drop_outdated(session, MysqlObjects.read(session), objects(id)) }
          end
        end

        # A table may refer to one in another database, so that has to be rid of the outdated first.
        # Views can depend on each other, and nothing tells in which order.
        def finish(id)
          at(id) do |name|
            session(name) do |session|
              fill(session) if @used
              failures = nil
              until @missing.empty? || failures == @missing.size
                failures = @missing.size
                @missing.reject! { |item| made?(session, item) }
              end
            end
          end
          @missing.map { explained(@failure, place(name(id))) }
        end

        private

        def at(id)
          name = place(name(id))
          explaining(name) { yield name }
        end

        # The default on Windows and macOS, and a setting on Linux.
        def folds_case?(session) = session.rows('SELECT @@lower_case_table_names').flatten.first.to_i.positive?

        # Tables may be created and emptied in any order without foreign key checks. No hour is missing or
        # comes twice in UTC.
        def settle(session)
          session.execute("SET SESSION lock_wait_timeout = #{PATIENCE}, innodb_lock_wait_timeout = #{PATIENCE}, " \
                          "foreign_key_checks = 0, sql_mode = '#{COPYING_MODE}', time_zone = '+00:00'")
        end

        # By name of the database; nil for one without a mark of its own.
        def marks(session, name = nil)
          condition = " WHERE schema_name = #{session.quote(name)}" if name
          empty = %w[table routine event].map do |kind|
            "NOT EXISTS (SELECT 1 FROM information_schema.#{kind}s WHERE #{kind}_schema = schema_name)"
          end
          session.rows(<<~SQL).to_h { |database, mark| [@folds_case ? database.downcase : database, mark] }
            SELECT schema_name, CASE WHEN UNIX_TIMESTAMP(created) = #{MARKED_AT} THEN routine_comment
              WHEN default_collation_name = '#{BLANK.last}' AND #{empty.join(' AND ')} THEN '#{UNFINISHED}' END
            FROM information_schema.schemata LEFT JOIN information_schema.routines
              ON routine_schema = schema_name AND routine_name = '#{MysqlObjects::MARK}' AND routine_type = 'PROCEDURE'
            #{condition}
          SQL
        end

        def study(session)
          @collation = collation(session, @template)
          @items = MysqlObjects.wanted(session)
          note_next_ids(session)
          @elsewhere = all_tables - with_own_rows(session)
          @copied = @seeded + used_tables(session, (all_tables & MIGRATION_TABLES) - @elsewhere)
        end

        # Where ids go on in the clones: as in a serial run, where the template does. Without its rows they
        # start at 1, as in the databases that Rails makes.
        def note_next_ids(session)
          return @items['TABLE'].each { |item| item.next_id = 1 } unless @rows

          @sequences = @items['SEQUENCE'].to_h do |item|
            [item.name, session.rows("SELECT next_not_cached_value FROM #{session.quote_name(item.name)}").first.first]
          end
        end

        def all_tables = @items.fetch('TABLE').map(&:name)

        # Asked before there is anything to read them from.
        def tables(session) = with_own_rows(session) - MIGRATION_TABLES

        def current?(name, id) = session(name) { |session| MysqlObjects.read(session) == objects(id) }

        # What the template holds, as it has to be in a worker's clone.
        def objects(id)
          clones = @siblings.to_h { |engine| [engine.place, "`#{engine.place(engine.name(id)).gsub('`', '``')}`"] }
          definitions = Hash.new do |known, (modes, strict)|
            known[[modes, strict]] = MysqlDefinition.new(clones, modes: modes, folds_case: @folds_case, strict: strict)
          end
          @items.transform_values do |items|
            items.map do |item|
              definition = definitions[[item.modes, !BY_SERVER.include?(item.kind)]]
              item.dup.tap { |copy| copy.sql = definition.requalify(confined(item)) }
            end
          end
        end

        def collation(session, database)
          session.rows('SELECT default_character_set_name, default_collation_name FROM information_schema.schemata ' \
                       "WHERE schema_name = #{session.quote(database)}").first
        end

        def create_database(name)
          session(MAINTENANCE) do |session|
            mark = mark_of_this_user(session, name)
            next if mark && collation(session, name) == @collation

            create(session, name) unless mark
            session.execute("ALTER DATABASE #{session.quote_name(name)} CHARACTER SET #{@collation.first} " \
                            "COLLATE #{@collation.last}")
          end
        end

        # Another one after a failure tells that the connection broke and was made again: the server may have
        # done what it was told, and its answer was lost.
        def session_id(session) = session.rows('SELECT CONNECTION_ID() AS id').first.first

        # This fails if there is one. A user who may not mark it is to find nothing left behind.
        def create(session, name)
          id = session_id(session)
          Runs.begin(identity, name)
          session.execute("CREATE DATABASE #{session.quote_name(name)} CHARACTER SET #{BLANK.first} " \
                          "COLLATE #{BLANK.last}")
          created = true
          self.class.sign(session, name, label(name))
          Runs.finish(identity, name)
        rescue StandardError
          drop(session, name) if created
          Runs.finish(identity, name) if created || session_id(session) == id
          raise
        end

        def clear(names)
          session(MAINTENANCE) do |session|
            names.select { |name| marks(session, name)[name] == UNFINISHED }.each do |name|
              drop(session, name)
              @marks.delete(name)
            end
          end
          names.clear
        end

        def drop(session, name) = session.execute("DROP DATABASE #{session.quote_name(name)}")

        # Returns what the clone lacks then.
        def drop_outdated(session, present, wanted)
          lasting = lasting(session, present, wanted)
          MysqlObjects::KINDS.reverse_each { |kind| (present[kind] - lasting[kind]).each { |item| item.drop(session) } }
          wanted.flat_map { |kind, items| items - lasting[kind] }
        end

        def lasting(session, present, wanted)
          lasting = present.to_h { |kind, items| [kind, items & wanted[kind]] }
          lasting['TABLE'].reject!(&:versioned?) # which would keep their history
          @next_ids = lasting['TABLE'].to_h { |item| [item.name, item.next_id] }
          tables = @next_ids.keys
          @used = row_counts(session, tables - @elsewhere)
          lasting.merge('TRIGGER' => lasting_triggers(present['TRIGGER'], wanted['TRIGGER'], tables))
        end

        # All of a table's or none, because their order counts.
        def lasting_triggers(present, wanted, tables)
          wanted = wanted.group_by(&:table)
          present.group_by(&:table).select do |table, triggers|
            tables.include?(table) && triggers == wanted[table] && triggers.none? { |trigger| fires?(trigger) }
          end.values.flatten
        end

        # Rows are deleted and copied, which is no concern of the app's triggers.
        def fires?(trigger)
          case trigger.event
          when 'DELETE' then @used.key?(trigger.table)
          when 'INSERT' then @copied.include?(trigger.table)
          end
        end

        def row_counts(session, tables)
          return {} if tables.empty?

          queries = tables.map do |table|
            some = "SELECT 1 FROM #{session.quote_name(table)} LIMIT #{FEW + 1}"
            "SELECT #{session.quote(table)}, COUNT(*) FROM (#{some}) some_rows"
          end
          session.rows(queries.join(' UNION ALL ')).to_h.select { |_table, count| count.positive? }
        end

        def fill(session)
          tables, @missing = @missing.partition { |item| BY_SERVER.include?(item.kind) }
          tables.each { |item| item.create(session) }
          copy_rows(session)
          @used = nil
        end

        def copy_rows(session)
          few, many = @used.partition { |_table, count| count <= FEW }.map { |tables| tables.map(&:first) }
          many.each do |table|
            session.execute("TRUNCATE TABLE #{session.quote_name(table)}")
            @next_ids[table] = 1
          end
          session.execute('START TRANSACTION')
          few.each { |table| session.execute("DELETE FROM #{session.quote_name(table)}") }
          @copied.each { |table| copy_table(session, table) }
          session.execute('COMMIT')
          restart(session)
        end

        # A serial run does not get back the ids that transactions used up before they were rolled back,
        # and it would take a write to disk for every table. So one without rows may be ahead.
        def restart(session)
          @items['TABLE'].each do |item|
            next if @elsewhere.include?(item.name)

            present = @next_ids.fetch(item.name, item.next_id)
            next if present == item.next_id || (present > item.next_id && !@used.key?(item.name))

            session.execute("ALTER TABLE #{session.quote_name(item.name)} AUTO_INCREMENT = #{item.next_id}")
          end
          @items['SEQUENCE'].each do |item|
            session.execute("ALTER SEQUENCE #{session.quote_name(item.name)} RESTART #{@sequences&.fetch(item.name)}")
          end
        end

        def copy_table(session, table)
          columns = session.rows(<<~SQL).flatten.map { |column| session.quote_name(column) }.join(', ')
            SELECT column_name FROM information_schema.columns
            WHERE table_schema = #{session.quote(@template)} AND table_name = #{session.quote(table)}
              AND COALESCE(generation_expression, '') = '' ORDER BY ordinal_position
          SQL
          target = session.quote_name(table)
          session.execute("INSERT INTO #{target} (#{columns}) " \
                          "SELECT #{columns} FROM #{session.quote_name(@template)}.#{target}")
        end

        def made?(session, item)
          item.create(session)
          true
        rescue StandardError => e
          raise unless item.kind == 'VIEW'

          @failure = e
          broken?(session, item)
        end

        # A view may be left from before a migration that dropped its table. It is of no use to a test
        # in the template either.
        def broken?(session, view)
          session.rows("SELECT 1 FROM #{session.quote_name(@template)}.#{session.quote_name(view.name)} LIMIT 0")
          false
        rescue StandardError => e
          Isolation.debug("#{view.name} is not copied, as it is broken in #{@template}, too: #{e.message}")
          true
        end

        def reason_for(message, name)
          case message
          when BINARY_LOG
            "Every worker needs a copy of #{@template}, and this server lets only administrators make its triggers " \
            'and functions, as it writes a binary log. On a server for tests, allow it with ' \
            '`SET GLOBAL log_bin_trust_function_creators = 1`, or start the server with --skip-log-bin.'
          when /1044:|to database '/ then forbidden(name)
          when FORBIDDEN
            "Every worker needs a copy of #{@template}, and your database user may not make all that is in it. " \
            "Allow it to, or set FAST_RSPEC_WORKERS=1 to run in one process on #{@template}."
          else super
          end
        end

        def name_length(name) = name.size

        def table_ref(session, table) = session.quote_name(table)

        def versions(session)
          tables = (MIGRATION_TABLES - ['ar_internal_metadata']) & session.rows(MysqlObjects::LISTS['TABLE']).flatten
          tables.flat_map { |table| session.rows("SELECT '#{table}', t.* FROM #{table} t") }
        end

        def columns(session)
          session.rows('SELECT table_name, column_name FROM information_schema.columns WHERE table_schema = database()')
        end
      end
    end
  end
end
