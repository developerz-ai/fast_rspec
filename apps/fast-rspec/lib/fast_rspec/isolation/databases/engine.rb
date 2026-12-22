# frozen_string_literal: true

module FastRspec
  module Isolation
    module Databases
      # Makes the workers' copies of one database, the template.
      #
      # Nothing is dropped, emptied or written to that was not made here. Every copy bears a mark that
      # says so, on the server or in the file; what has none is somebody else's.
      class Engine
        # Which database the template is, however it is addressed: its server, and the name there.
        attr_reader :identity
        # The workers whose clones this process has made.
        attr_reader :made

        # A template without a name leads to a database that only the server knows.
        def self.nameless?(template) = template.empty?

        # `connector.session(database) { |session| }` yields an object answering execute(sql),
        # rows(sql), quote(string) and quote_name(identifier). Without `rows` a clone has the
        # template's schema only.
        def initialize(connector, template, rows: true)
          @connector = connector
          @template = template
          @rows = rows
          @run = 1
          @namers = []
          @made = []
        end

        # `namer` gives the name that the user chose for a worker's database, if they did.
        def named_by(&namer) = @namers << namer

        def user_name(id) = @namers.lazy.filter_map { |namer| namer.call(id) }.first

        def name(id) = user_name(id) || clone_name(id, @run)

        def server = identity[0...-1]

        # Settles the names of the clones, once all templates of the run are known. Rails leaves
        # databases by these names, and one may hold somebody's data: a set of names that has one
        # we did not make is passed over, as is that of another run going on.
        def claim(workers, engines)
          @siblings = engines.select { |engine| engine.server == server }
          return report_company(workers) if user_name(0)

          @run = Runs.number(identity) do |run|
            Array.new(workers) { |id| place(clone_name(id, run)) }.all? { |name| free?(name) }
          end
        end

        # What is left to do once the databases of all templates are there; returns the errors of
        # what may work when the others have had their turn.
        def finish(_id) = []

        # By which a database is known on its server.
        def place(name = @template) = name

        private

        def clone_name(id, run) = Databases.clone_name(@template, id, run)

        def session(name, &) = @connector.session(name, &)

        def free?(name)
          return false if @siblings.any? { |engine| engine.place == name }
          return true unless foreign?(name)

          Isolation.debug("#{name} is there and was not made by fast_rspec, so it is left alone")
          false
        end

        # The user's names are the same in every run.
        def report_company(workers)
          return if Runs.number([*identity, 'named']) { true } == 1

          warn("fast_rspec: another run is using #{Array.new(workers) { |id| name(id) }.uniq.join(', ')} at the same " \
               'time, as TEST_ENV_NUMBER names them in database.yml. Tests of both see what the other writes.')
        end

        # A database that the user has named for a worker, and made: it is used, never replaced. It may
        # hold more than the template, but what it lacks would fail tests in that worker only.
        def check_complete(name)
          @shape ||= session(@template) { |session| shape(session) }
          missing, = @shape - session(name) { |session| shape(session) }
          return true unless missing

          raise Error, <<~MESSAGE
            #{name}, which TEST_ENV_NUMBER names in database.yml, is not up to date. It lacks what is in #{@template}:
              #{missing.join(' ')}
            fast_rspec did not make it, so it leaves it as it is. Bring it up to date the way you made it
            (`rake parallel:prepare`), or drop it: fast_rspec then makes a copy, and keeps that up to date.
          MESSAGE
        end

        def refuse(name)
          raise Error, "#{name} is there, and is not a copy that fast_rspec has made of #{@template}. It is left as " \
                       'it is: rename it, or drop it if nobody needs it.'
        end
      end
    end
  end
end
