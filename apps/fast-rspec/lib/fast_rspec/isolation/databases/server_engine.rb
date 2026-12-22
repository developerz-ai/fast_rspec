# frozen_string_literal: true

require 'fast_rspec/isolation/databases/engine'

module FastRspec
  module Isolation
    module Databases
      # What PostgreSQL and MySQL have in common. A clone outlives the run and is used again.
      class ServerEngine < Engine
        # What the servers answer a user who may not create or drop a database.
        FORBIDDEN = /InsufficientPrivilege|(?:Access|command) denied/
        # Seconds to wait for a lock. A killed worker's session is gone sooner; a database browser
        # may keep a transaction open for days.
        PATIENCE = 5

        def prepare
          session(@template) do |session|
            @folds_case = folds_case?(session)
            @template = place
            @identity = [self.class.name, *server_id(session), @template]
            @marks = marks(session)
            @seeded = @rows ? used_tables(session, tables(session)) : []
            study(session)
          end
        end

        # Of tables that belong to the app.
        def rows? = @connector.current { |session| used_tables(session, tables(session)).any? }

        # Whether the database that the user named for a worker can be used as it is.
        def ready?(id)
          name = place(user_name(id))
          return true if name == @template
          return false unless @marks.key?(name)

          foreign?(name) ? check_complete(name) : current?(name, id)
        end

        # Clones are kept for the next run. One that a test has made again, as Rails' `db:test:prepare`
        # does here or in a subprocess, has lost its mark, and would be somebody else's then.
        def release(id)
          return unless made.delete(id)

          name = place(name(id))
          session(self.class::MAINTENANCE) do |session|
            sign(session, name) if marks(session, name).any? { |_name, mark| mark.nil? }
          end
        rescue StandardError => e
          Isolation.debug("#{name} may be without its mark: #{e.message}")
        end

        # Servers cut an overlong name short, which could turn it into the template's or another
        # clone's name.
        def place(name = @template)
          return @folds_case ? name.downcase : name if name_length(name) <= self.class::MAX_NAME

          raise Error, "#{name} is longer than the #{self.class::MAX_NAME} #{self.class::NAME_UNIT} the server keeps " \
                       "of a database name: shorten #{@template}'s name, or disable the isolation with " \
                       'FAST_RSPEC_DISABLE=databases.'
        end

        private

        # Whether names that differ only in case are one database.
        def folds_case?(_session) = false

        def session(name)
          @connector.session(name) do |session|
            settle(session)
            yield session
          end
        end

        def label(name) = "#{name}: fast_rspec's copy of #{@template}"

        def ours?(name, mark) = mark.to_s.lines(chomp: true).first == label(name)

        def foreign?(name) = @marks.key?(name) && !ours?(name, @marks[name])

        # Asked of the server again right before a database is changed. Nil when there is none.
        def own_mark(session, name)
          mark = marks(session, name).fetch(name) { return }
          ours?(name, mark) ? mark : refuse(name)
        end

        def explaining(name)
          yield
        rescue StandardError => e
          raise unless (reason = reason_for(e.message, name))

          raise Error, "#{reason}\n  #{e.message.lines.first.chomp}"
        end

        def reason_for(message, name)
          case message
          when FORBIDDEN
            "Every worker needs a copy of #{@template}, and your database user may not make #{name}. Allow it to " \
            "create #{self.class::NEEDED}, or set FAST_RSPEC_WORKERS=1 to run in one process on #{@template}. Tests " \
            'that can share a database need no copies: FAST_RSPEC_DISABLE=databases.'
          when self.class::BUSY
            "Another session is busy in #{name}, fast_rspec's copy of #{@template} for a worker: a console or a " \
            'database browser with an open transaction, or a process that a test left behind. Close it and run again.'
          end
        end

        def used_tables(session, candidates)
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
