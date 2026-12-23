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
            @identity = [self.class.name, *self.class.server_id(session), @template]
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
          return @alone == false ? missing_beside_another_run(name) : false unless @marks.key?(name)
          return current?(name, id) if @alone && !foreign?(name)

          check_complete(name, foreign?(name))
        end

        # Before the workers began.
        def there?(name) = @marks.key?(@folds_case ? name.downcase : name)

        def unlisted? = Runs::UNLISTED.cover?(@run)

        def discard(workers)
          return unless unlisted?

          session(self.class::MAINTENANCE) do |session|
            Array.new(workers) { |id| place(name(id)) }.each do |name|
              drop(session, name) if ours?(name, marks(session, name)[name])
            end
          end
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

        # Another one after a failure tells that the connection broke and was made again: the server may have
        # done what it was told, and its answer was lost.
        def session_id(session) = session.rows(self.class::SESSION_ID).first.first

        # A worker that is told to leave, as another could not start, is thrown out of whatever it is doing.
        # The server does what it was told all the same, and nobody would know of the result. Signals
        # reach the main thread, so another one sees this through.
        def see_through
          thread = Thread.new do
            Thread.current.report_on_exception = false
            yield
          end
          thread.value
        ensure
          thread&.join
        end

        # Another run may just have made them.
        def join(...)
          super
          session(self.class::MAINTENANCE) { |session| @marks = marks(session) } unless @alone
        end

        def foreign(names)
          @marks = session(self.class::MAINTENANCE) { |session| marks(session) }
          names.select { |name| foreign?(name) }
        end

        def ours?(name, mark) = mark.to_s.lines(chomp: true).first == label(name)

        def foreign?(name) = @marks.key?(name) && !ours?(name, @marks[name])

        # Asked of the server again right before a database is changed. Nil when there is none.
        def own_mark(session, name)
          mark = marks(session, name).fetch(name) { return }
          ours?(name, mark) ? mark : refuse(name)
        end

        def explaining(name)
          yield
        rescue Error
          raise
        rescue StandardError => e
          raise explained(e, name)
        end

        def explained(error, name)
          reason = reason_for(error.message, name) or return error

          Error.new("#{reason}\n  #{error.message.lines.first.chomp}")
        end

        def reason_for(message, name)
          return unless message.match?(self.class::BUSY)

          "Another session is busy in #{name}, fast_rspec's copy of #{@template} for a worker: a console or a " \
            'database browser with an open transaction, or a process that a test left behind. Close it and run again.'
        end

        # Of a user who may not create databases.
        def forbidden(name)
          "Every worker needs a copy of #{@template}, and your database user may not make #{name}. Allow it to " \
            "create #{self.class::NEEDED}, or set FAST_RSPEC_WORKERS=1 to run in one process on #{@template}. " \
            'Tests that can share a database need no copies: FAST_RSPEC_DISABLE=databases.'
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
