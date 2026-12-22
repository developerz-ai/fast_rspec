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
        def initialize(connector, template)
          @connector = connector
          @template = template
        end

        def prepare
          @connector.session(@template) do |session|
            @signature = signature(session, @template)
            @seeded = non_empty_tables(session)
            # Asked once here, it saves every worker a connection.
            @existing = database_names(session)
          end
        end

        def provision(id)
          name = clone_name(id)
          raise Error, "#{name} would be #{@template} itself" if name == @template

          recreate(name) unless reset(name)
          name
        end

        def ensure_named(name)
          recreate(name) unless name == @template || current?(name)
        end

        # Kept for the next run.
        def release(_name) = nil

        private

        def current?(name)
          @existing.include?(name) && @connector.session(name) { |session| signature(session, name) == @signature }
        end

        # Servers cut an overlong name short, which could turn a clone's name into the template's.
        # PostgreSQL counts bytes, MySQL characters, of which there are never more.
        def clone_name(id)
          suffix = Databases.clone_name('', id)
          "#{@template.byteslice(0, self.class::MAX_NAME - suffix.bytesize).scrub('')}#{suffix}"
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
