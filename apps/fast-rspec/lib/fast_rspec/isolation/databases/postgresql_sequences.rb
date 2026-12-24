# frozen_string_literal: true

module FastRspec
  module Isolation
    module Databases
      # Where ids go on in a clone.
      module PostgresqlSequences
        USER_SCHEMA = "NOT IN ('pg_catalog', 'information_schema') AND nspname NOT LIKE 'pg\\_%'"
        # Quoted, as dots may be part of either.
        NAME = "quote_ident(nspname) || '.' || quote_ident(relname)"

        OF_SEQUENCES = <<~SQL.freeze
          FROM pg_class JOIN pg_namespace ON pg_namespace.oid = relnamespace
          WHERE CASE relkind WHEN 'S' THEN has_sequence_privilege(pg_class.oid, 'SELECT') END AND nspname #{USER_SCHEMA}
        SQL
        # Where those start that a column owns, which takes its ids from there.
        STARTS = <<~SQL.freeze
          SELECT #{NAME}, (pg_sequence_parameters(pg_class.oid)).start_value::text #{OF_SEQUENCES}
            AND EXISTS (SELECT 1 FROM pg_depend WHERE classid = 'pg_class'::regclass AND objid = pg_class.oid
                          AND refclassid = 'pg_class'::regclass AND deptype IN ('a', 'i'))
        SQL

        private

        # By name of the sequence, where it is and whether it has given that number.
        def counters(session)
          queries = session.rows("SELECT #{NAME} #{OF_SEQUENCES}").flatten.map do |name|
            "SELECT #{session.quote(name)}, last_value::text, is_called::text FROM #{name}"
          end
          queries.empty? ? {} : session.rows(queries.join(' UNION ALL ')).to_h { |name, *state| [name, state] }
        end

        # As above, where they start over, as in the databases that Rails makes.
        def starts(session) = session.rows(STARTS).to_h { |name, start| [name, [start, 'false']] }

        # Ids go on as in a serial run, where the template does. TRUNCATE sees to neither the sequence of a
        # table that no row got into, nor that of a partitioned one. A row that is rolled back uses up its id.
        def restart(session)
          present = counters(session)
          moved = @counters.reject { |name, state| present.fetch(name, state) == state }
          return if moved.empty?

          session.rows(moved.map { |name, state| "SELECT setval(#{session.quote(name)}, #{state.join(', ')})" }
                            .join(' UNION ALL '))
        end
      end
    end
  end
end
