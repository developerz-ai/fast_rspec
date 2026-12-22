# frozen_string_literal: true

require 'fast_rspec/isolation/databases/mysql_definition'
require 'fast_rspec/isolation/databases/mysql_objects'
require 'fast_rspec/isolation/databases/server_engine'

module FastRspec
  module Isolation
    module Databases
      # MySQL cannot copy a database, so its objects are replayed from SHOW CREATE and its rows copied
      # from one database to the other on the server. Every one of these statements waits for the
      # disk, several times. A clone is therefore brought in line with the template, new or used,
      # rather than made anew: only what differs is dropped and created.
      class Mysql < ServerEngine
        MAX_NAME = 64
        NAME_UNIT = 'characters'
        NEEDED = 'databases and routines (the mark of a copy is one)'
        BUSY = /Lock wait timeout exceeded/
        MAINTENANCE = nil # a session does not need a database
        # An id of 0 must be copied as it is.
        COPYING_MODE = 'NO_AUTO_VALUE_ON_ZERO'
        MIGRATION_TABLES = %w[schema_migrations ar_internal_metadata schema_info].freeze
        # Kinds that have to be there before the rows, and whose SQL is the server's own.
        BY_SERVER = %w[SEQUENCE TABLE].freeze
        # Rows that are quicker deleted than a table is truncated, which takes several writes to disk.
        FEW = 1000

        # Tells the user of SQL that cannot be cloned now, not in every worker.
        def claim(...)
          super
          objects(0) unless user_name(0)
        end

        # Leaves what the clone and the template have in common.
        def provision(id)
          at(id) do |name|
            uninterrupted { create_database(name) }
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
          @missing.map { @failure }
        end

        private

        def at(id)
          name = place(name(id))
          explaining(name) { yield name }
        end

        # The default on Windows and macOS, and a setting on Linux.
        def folds_case?(session) = session.rows('SELECT @@lower_case_table_names').flatten.first.to_i.positive?

        # Tables may be created and emptied in any order without foreign key checks.
        def settle(session)
          session.execute("SET SESSION lock_wait_timeout = #{PATIENCE}, innodb_lock_wait_timeout = #{PATIENCE}, " \
                          "foreign_key_checks = 0, sql_mode = '#{COPYING_MODE}'")
        end

        # MariaDB has no `server_uuid`, and one in a copied data directory is a copy, too.
        def server_id(session)
          names = "'hostname', 'port', 'socket', 'datadir', 'server_uuid'"
          session.rows("SHOW GLOBAL VARIABLES WHERE Variable_name IN (#{names})").map { |row| row.map(&:to_s) }.sort
        end

        # By name of the database; nil for one without the procedure.
        def marks(session, name = nil)
          condition = " WHERE schema_name = #{session.quote(name)}" if name
          session.rows(<<~SQL).to_h { |database, mark| [@folds_case ? database.downcase : database, mark] }
            SELECT schema_name, routine_comment FROM information_schema.schemata
            LEFT JOIN information_schema.routines
              ON routine_schema = schema_name AND routine_name = '#{MysqlObjects::MARK}'#{condition}
          SQL
        end

        def study(session)
          @collation = collation(session, @template)
          @items = MysqlObjects.read(session)
          @copied = @seeded + used_tables(session, all_tables & MIGRATION_TABLES)
        end

        def all_tables = @items.fetch('TABLE').map(&:name)

        # Asked before there is anything to read them from.
        def tables(session) = session.rows(MysqlObjects::LISTS.fetch('TABLE')).flatten - MIGRATION_TABLES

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
              item.dup.tap { |copy| copy.sql = definition.requalify(item.sql) }
            end
          end
        end

        # In a thread, which an interrupt of this one waits for: none must come between a database and its
        # mark. There may be two, one from the terminal and one from the run that ends.
        def uninterrupted(&)
          thread = Thread.new(&)
          thread.report_on_exception = false
          thread.value
        ensure
          wait_for(thread)
        end

        def wait_for(thread)
          thread.join if thread.alive?
        ensure
          wait_for(thread) if thread.alive?
        end

        def collation(session, database)
          session.rows('SELECT default_character_set_name, default_collation_name FROM information_schema.schemata ' \
                       "WHERE schema_name = #{session.quote(database)}").first
        end

        def create_database(name)
          session(MAINTENANCE) do |session|
            exists = own_mark(session, name)
            next if exists && collation(session, name) == @collation

            session.execute("#{exists ? 'ALTER' : 'CREATE'} DATABASE #{session.quote_name(name)} " \
                            "CHARACTER SET #{@collation.first} COLLATE #{@collation.last}")
            sign_new(session, name) unless exists
          end
        end

        # Without the mark it would be in the way of every later run.
        def sign_new(session, name)
          sign(session, name)
        rescue StandardError
          session.execute("DROP DATABASE #{session.quote_name(name)}")
          raise
        end

        def sign(session, name)
          mark = "#{session.quote_name(name)}.#{MysqlObjects::MARK}"
          session.execute("CREATE PROCEDURE #{mark}() COMMENT #{session.quote(label(name))} BEGIN END")
        end

        # Returns what the clone lacks then.
        def drop_outdated(session, present, wanted)
          lasting = lasting(session, present, wanted)
          MysqlObjects::KINDS.reverse_each { |kind| (present[kind] - lasting[kind]).each { |item| item.drop(session) } }
          wanted.flat_map { |kind, items| items - lasting[kind] }
        end

        def lasting(session, present, wanted)
          lasting = present.to_h { |kind, items| [kind, items & wanted[kind]] }
          lasting['TABLE'].reject!(&:versioned?) # which would keep their history
          tables = lasting['TABLE'].map(&:name)
          @used = row_counts(session, tables)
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
          many.each { |table| session.execute("TRUNCATE TABLE #{session.quote_name(table)}") }
          session.execute('START TRANSACTION')
          few.each { |table| session.execute("DELETE FROM #{session.quote_name(table)}") }
          @copied.each { |table| copy_table(session, table) }
          session.execute('COMMIT')
          restart(session, few)
        end

        # Ids go on after the rows that were copied.
        def restart(session, tables)
          @items['TABLE'].each do |item|
            next unless item.counts_ids? && tables.include?(item.name)

            session.execute("ALTER TABLE #{session.quote_name(item.name)} AUTO_INCREMENT = 1")
          end
          @items['SEQUENCE'].each { |item| session.execute("ALTER SEQUENCE #{session.quote_name(item.name)} RESTART") }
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
          false
        end

        def name_length(name) = name.size

        def table_ref(session, table) = session.quote_name(table)

        def shape(session)
          versions = (MIGRATION_TABLES - ['ar_internal_metadata']) & session.rows(MysqlObjects::LISTS['TABLE']).flatten
          columns = 'SELECT table_name, column_name FROM information_schema.columns WHERE table_schema = database()'
          session.rows(columns) + versions.flat_map { |table| session.rows("SELECT '#{table}', t.* FROM #{table} t") }
        end
      end
    end
  end
end
