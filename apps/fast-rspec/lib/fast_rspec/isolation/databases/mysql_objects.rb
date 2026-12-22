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
        ROUTINES = 'SELECT routine_name FROM information_schema.routines WHERE routine_schema = database() ' \
                   "AND routine_type = '%s' AND routine_name <> '#{MARK}' ORDER BY 1".freeze
        LISTS = {
          'SEQUENCE' => "#{OF_TABLES} AND table_type = 'SEQUENCE' ORDER BY 1",
          'TABLE' => "#{OF_TABLES} AND table_type IN ('BASE TABLE', 'SYSTEM VERSIONED') ORDER BY 1",
          'FUNCTION' => format(ROUTINES, 'FUNCTION'), 'PROCEDURE' => format(ROUTINES, 'PROCEDURE'),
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

        # Of a trigger, `table` and `event` are what fires it.
        Item = Struct.new(:kind, :name, :sql, :settings, :table, :event) do
          def ==(other) = traits == other.traits
          alias_method :eql?, :==
          def hash = traits.hash

          # MySQL mentions the character set of a column that was given a collation, but not of one that
          # has it from its table. In a copy every column was given it.
          def traits = [kind, name, sql.gsub(/ CHARACTER SET \w+(?= COLLATE \w)/, ''), settings, table, event]

          def modes = settings['sql_mode'].to_s

          def create(session)
            settings.each do |name, value|
              session.execute("SET @previous_#{name} = @@SESSION.#{name}")
              session.execute("SET SESSION #{name} = #{session.quote(value)}")
            end
            session.execute(sql)
          ensure
            settings.each_key { |name| session.execute("SET SESSION #{name} = @previous_#{name}") }
          end

          def drop(session) = session.execute("DROP #{kind} #{session.quote_name(name)}")

          def counts_ids? = sql.match?(/ AUTO_INCREMENT\b/i)

          # MariaDB's, which remember every row they had.
          def versioned? = sql.include?('WITH SYSTEM VERSIONING')
        end

        class << self
          # Those of the session's own database, whose name the server leaves out where it can.
          def read(session)
            KINDS.to_h do |kind|
              [kind, session.rows(LISTS.fetch(kind)).map { |name, *trigger| item(session, kind, name, trigger) }]
            end
          end

          private

          def item(session, kind, name, trigger)
            row = session.rows("SHOW CREATE #{kind} #{session.quote_name(name)}").first
            sql = row[SQL.fetch(kind)] or
              raise Error, "your database user may not see how #{kind.downcase} #{name} is made, so it cannot be cloned"
            # Where ids go on is no part of what a table is.
            sql = sql.sub(/^(\) ENGINE=\w+) AUTO_INCREMENT=\d+/, '\1') if kind == 'TABLE'
            Item.new(kind, name, sql, SETTINGS.fetch(kind).transform_values { |column| row[column] }, *trigger)
          end
        end
      end
    end
  end
end
