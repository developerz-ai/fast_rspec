# frozen_string_literal: true

module FastRspec
  module Isolation
    module Databases
      # What PostgreSQL and MySQL have in common. A clone outlives the run and is reused while
      # its schema equals the template's; the schema itself is compared, so neither a stale
      # clone nor one altered by a test's own DDL can pass for a good one.
      #
      # `connector.session(database) { |session| }` yields an object answering
      # execute(sql), rows(sql), quote(string) and quote_name(identifier).
      class ServerEngine
        # What the servers answer a user who may not create or drop a database.
        FORBIDDEN = /InsufficientPrivilege|(?:Access|command) denied/

        # Without `rows` a clone has the template's schema only.
        def initialize(connector, template, run = 1, rows: true)
          @connector = connector
          @template = template
          @run = run
          @rows = rows
        end

        def prepare
          @connector.session(@template) do |session|
            @folds_case = folds_case?(session)
            @template = stored(@template)
            @signature = signature(session, @template)
            @seeded = @rows ? non_empty_tables(session) : []
            # Asked once here, it saves every worker a connection.
            @existing = database_names(session).map { |name| stored(name) }
          end
        end

        # Of tables that belong to the app.
        def rows? = @connector.current { |session| non_empty_tables(session).any? }

        def provision(id)
          name = fitting(Databases.clone_name(@template, id, @run))
          make_copy(name) unless reset(name)
          name
        end

        def ensure_named(name)
          name = stored(name)
          return if name == @template

          make_copy(name) unless current?(fitting(name))
        end

        # Kept for the next run.
        def release(_name) = nil

        private

        # Whether names that differ only in case are one database, which `DROP DATABASE` would then
        # take for the template.
        def folds_case?(_session) = false

        def make_copy(name)
          recreate(name)
        rescue StandardError => e
          raise unless e.message.match?(FORBIDDEN)

          raise Error, <<~MESSAGE
            Every worker needs a copy of #{@template}, and your database user may not create #{name}:
              #{e.message.lines.first.chomp}
            Allow it to create databases, or set FAST_RSPEC_WORKERS=1 to run in one process on #{@template}. Tests
            that can share a database need no copies: FAST_RSPEC_DISABLE=databases.
          MESSAGE
        end

        def stored(name) = @folds_case ? name.downcase : name

        def current?(name)
          @existing.include?(name) && @connector.session(name) { |session| signature(session, name) == @signature }
        end

        # Servers cut an overlong name short, which could turn it into the template's or another
        # clone's name, and the database by that name would be dropped.
        def fitting(name)
          return name if name_length(name) <= self.class::MAX_NAME

          raise Error, "#{name} is longer than the #{self.class::MAX_NAME} #{self.class::NAME_UNIT} the server keeps " \
                       "of a database name: shorten #{@template}'s name, or disable the isolation with " \
                       'FAST_RSPEC_DISABLE=databases.'
        end

        def signature(session, database)
          require 'digest'
          Digest::SHA256.hexdigest(schema_rows(session, database).inspect)
        end

        def non_empty_tables(session, candidates = tables(session))
          return [] if candidates.empty?

          # MySQL before 8.0 wants a FROM ahead of WHERE.
          queries = candidates.map do |table|
            "SELECT #{session.quote(table)} FROM (SELECT 1 AS one) source " \
              "WHERE EXISTS (SELECT 1 FROM #{table_ref(session, table)})"
          end
          session.rows(queries.join(' UNION ALL ')).flatten
        end
      end
    end
  end
end
