# frozen_string_literal: true

module FastRspec
  module Isolation
    module Databases
      # What there is in a MySQL database, as SHOW CREATE has it: the one description of a table or a
      # routine that leaves nothing out, whatever the version of the server.
      module MysqlObjects
        # In the order they can be made. MariaDB's sequences may be the default of a column, and views
        # may call functions.
        KINDS = %w[SEQUENCE TABLE FUNCTION PROCEDURE VIEW TRIGGER EVENT].freeze

        # The procedure that marks a clone. No query for tables or views, such as one that a suite
        # goes through, comes across it.
        MARK = 'fast_rspec_copy'

        OF_TABLES = 'SELECT table_name FROM information_schema.tables WHERE table_schema = database()'
        OF_BASE_TABLES = "#{OF_TABLES} AND table_type IN ('BASE TABLE', 'SYSTEM VERSIONED')".freeze
        ROUTINES = 'SELECT routine_name FROM information_schema.routines WHERE routine_schema = database() ' \
                   "AND routine_type = '%s'"
        LISTS = {
          'SEQUENCE' => "#{OF_TABLES} AND table_type = 'SEQUENCE' ORDER BY 1",
          'TABLE' => "#{OF_BASE_TABLES} ORDER BY 1",
          'FUNCTION' => "#{format(ROUTINES, 'FUNCTION')} ORDER BY 1",
          'PROCEDURE' => "#{format(ROUTINES, 'PROCEDURE')} AND routine_name <> '#{MARK}' ORDER BY 1",
          'VIEW' => "#{OF_TABLES} AND table_type = 'VIEW' ORDER BY 1",
          # As they fire: nothing else tells the order of two for the same event.
          'TRIGGER' => 'SELECT trigger_name, event_object_table, event_manipulation FROM information_schema.triggers ' \
                       'WHERE trigger_schema = database() ORDER BY 2, 3, action_timing, action_order',
          'EVENT' => 'SELECT event_name FROM information_schema.events WHERE event_schema = database() ORDER BY 1'
        }.freeze

        # Where SHOW CREATE has the SQL, and where the settings that this was written under.
        SQL = { 'SEQUENCE' => 1, 'TABLE' => 1, 'VIEW' => 1, 'TRIGGER' => 2, 'FUNCTION' => 2, 'PROCEDURE' => 2,
                'EVENT' => 3 }.freeze
        OF_CODE = { 'sql_mode' => 1, 'collation_connection' => 4 }.freeze
        SETTINGS = {
          'SEQUENCE' => {}, 'TABLE' => {}, 'VIEW' => { 'collation_connection' => 3 },
          'TRIGGER' => OF_CODE, 'FUNCTION' => OF_CODE, 'PROCEDURE' => OF_CODE,
          'EVENT' => { 'sql_mode' => 1, 'collation_connection' => 5, 'time_zone' => 2 }
        }.freeze

        # In whose name a view or a routine works, and the rights that it takes to make one in the name of
        # somebody else.
        DEFINER = /\A(CREATE (?:\w+=\w+ )*)DEFINER=`(?:[^`]|``)*`(?:@`(?:[^`]|``)*`)?/
        SET_DEFINER = "'SUPER', 'SET_USER_ID', 'SET_ANY_DEFINER', 'SET USER'"

        # Where ids go on. That is no part of what a table is.
        NEXT_ID = /^(\) ENGINE=\w+) AUTO_INCREMENT=(\d+)/

        TRANSACTIONAL = /^\) ENGINE=(?:InnoDB|ROCKSDB|TokuDB|ndbcluster)\b/

        CHARACTER_SET = /('(?:[^'\\]|\\.|'')*'|`(?:[^`]|``)*`)| CHARACTER SET \w+(?= COLLATE \w)/m

        # Of a trigger, `table` and `event` are what fires it. `next_id` is where the ids of a table go on.
        Item = Struct.new(:kind, :name, :sql, :settings, :table, :event, :next_id) do
          def ==(other)
            %i[kind name settings table event].all? { |trait| self[trait] == other[trait] } &&
              (sql == other.sql || (kind == 'TABLE' && plain_sql == other.plain_sql))
          end

          # MySQL mentions the character set of a column that was given a collation, but not of one that
          # has it from its table. In a copy every column was given it. Names and strings stay as they are.
          def plain_sql = sql.gsub(CHARACTER_SET) { Regexp.last_match(1) }

          def modes = settings['sql_mode'].to_s

          def create(session)
            settings.each do |name, value|
              session.execute("SET @previous_#{name} = @@SESSION.#{name}")
              session.execute("SET SESSION #{name} = #{session.quote(value)}")
            end
            session.execute(next_id.to_i > 1 ? sql.sub(/^\) ENGINE=\w+/) { "#{_1} AUTO_INCREMENT=#{next_id}" } : sql)
          ensure
            settings.each_key { |name| session.execute("SET SESSION #{name} = @previous_#{name}") }
          end

          def drop(session) = session.execute("DROP #{kind} #{session.quote_name(name)}")

          def hand_over(account) = sql.sub!(DEFINER) { "#{Regexp.last_match(1)}DEFINER=#{account}" }

          # Others, such as MyISAM's, may not be written to in a transaction where the server insists on GTID, as
          # MySQL 9.5 does by default.
          def transactional? = sql.match?(TRANSACTIONAL)

          # MariaDB's, which remember every row they had.
          def versioned? = sql.include?('WITH SYSTEM VERSIONING')
        end

        class << self
          # Those of the session's own database, whose name the server leaves out where it can. One question for each
          # object, as nothing that is cheaper to ask for tells of every change: times are whole seconds, and
          # views have none.
          def read(session)
            KINDS.to_h do |kind|
              [kind, session.rows(LISTS.fetch(kind)).map { |name, *trigger| item(session, kind, name, trigger) }]
            end
          end

          # Of the template, as its user can make them. The copy of what another user has made, an
          # administrator who loaded the schema say, is their own if they have no right to more.
          def wanted(session)
            items = read(session)
            account = own_account(session) if items.values.flatten.any? { |item| item.sql.match?(DEFINER) }
            items.each_value { |of_kind| of_kind.each { |item| item.hand_over(account) } } if account
            items
          end

          private

          # Nil for a user who may make them in any name.
          def own_account(session)
            user, _, host = session.rows('SELECT CURRENT_USER()').first.first.rpartition('@')
            rights = session.rows(<<~SQL)
              SELECT 1 FROM information_schema.user_privileges
              WHERE privilege_type IN (#{SET_DEFINER}) AND grantee = #{session.quote("'#{user}'@'#{host}'")}
            SQL
            [user, host].map { |part| session.quote_name(part) }.join('@') if rights.empty?
          end

          def item(session, kind, name, trigger)
            row = session.rows("SHOW CREATE #{kind} #{session.quote_name(name)}").first
            sql = row[SQL.fetch(kind)] or raise Error, <<~MESSAGE
              Every worker needs a copy of the test database, and #{kind.downcase} #{name} belongs to another user, so your
              database user is not shown its code. Let the user of the tests load the schema, or give it the right to see
              the code: `GRANT SHOW_ROUTINE ON *.* TO ...`, or `GRANT SELECT ON mysql.proc TO ...` on MariaDB.
            MESSAGE
            item = Item.new(kind, name, +sql, SETTINGS.fetch(kind).transform_values { |column| row[column] }, *trigger)
            item.next_id = item.sql.sub!(NEXT_ID, '\1') ? Regexp.last_match(2).to_i : 1 if kind == 'TABLE'
            item
          end
        end
      end
    end
  end
end
