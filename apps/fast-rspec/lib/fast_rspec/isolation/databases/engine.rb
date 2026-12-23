# frozen_string_literal: true

module FastRspec
  module Isolation
    module Databases
      # Makes the workers' copies of one database, the template.
      #
      # Nothing is dropped, emptied or written to that was not made here. Every copy bears a mark that
      # says so, on the server or in the file, and that is good for this one database: what has none, or
      # has it from another, is somebody else's.
      class Engine
        BUSY_ELSEWHERE = 'Another run is using the databases named there, so they are not touched now: start again ' \
                         'when it has finished.'
        FOREIGN = <<~MESSAGE.chomp
          fast_rspec did not make it, so it leaves it as it is. Bring it up to date the way you made it
          (`rake parallel:prepare`), or drop it: fast_rspec then makes a copy, and keeps that up to date.
        MESSAGE
        PERHAPS_BUSY = 'Nothing tells whether another run is using it, so it is not touched. If none is, drop it: ' \
                       'fast_rspec then makes a new one.'

        # Which database the template is, however it is addressed: its server, and the name there.
        attr_reader :identity

        # The database that a configuration without a name leads to; nil if that is none.
        def self.default_name(_connector) = nil

        # The name of the template, for telling the user which clones were left out.
        def template_name = @template

        # `connector.session(database) { |session| }` yields an object answering execute(sql),
        # rows(sql), quote(string) and quote_name(identifier). Without `rows` a clone has the
        # template's schema only.
        def initialize(connector, template, rows: true)
          @connector = connector
          @template = template
          @rows = rows
          @run = 1
          @namers = []
        end

        # `namer` gives the name that the user chose for a worker's database, if they did.
        def named_by(&namer) = @namers << namer

        def user_name(id) = @namers.lazy.filter_map { |namer| namer.call(id) }.first

        # No derived name without a lock: two runs could then name and use one another's clones.
        def name(id) = user_name(id) || (clone_name(id, @run) if locked?)

        def server = identity[0...-1]

        # Settles the names of the clones, once all templates of the run are known. Rails leaves
        # databases by these names, and one may hold somebody's data: a set of names that has one
        # we did not make is passed over, as is that of another run going on.
        def claim(workers, engines)
          @siblings = engines.select { |engine| engine.server == server }
          return join(workers) if user_name(0)

          @run = Runs.number(identity) do |run, unfinished|
            clear(unfinished) if unfinished.any?
            Array.new(workers) { |id| place(clone_name(id, run)) }.all? { |name| free?(name) }
          end
          @locked = !@run.nil?
        end

        # No run without an ownership lock may make or use clones: another run could be using their
        # names at the same time.
        def locked? = user_name(0) ? true : @locked != false

        # Once the databases that the user named are there.
        def share = (Runs.share(identity) if user_name(0))

        # Databases with the name of a clone that were made by something else while the tests ran.
        def strangers(workers)
          return [] if user_name(0) || !locked?

          foreign(Array.new(workers) { |id| place(name(id)) })
        end

        # What the mark of a clone says.
        def label(name) = "#{name}: fast_rspec's copy of #{@template}"

        # What a worker leaves behind.
        def release(_id) = nil

        # In the parent, what an unlisted run leaves behind.
        def discard(_workers) = nil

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

        # The user's names are the same in every run. Only a run that has the databases to itself makes and
        # renews them.
        def join(workers)
          @alone = Runs.alone?(identity) { |unfinished| clear(unfinished) if unfinished.any? }
          return unless @alone == false

          warn("fast_rspec: another run is using #{Array.new(workers) { |id| name(id) }.uniq.join(', ')} at the same " \
               'time, as TEST_ENV_NUMBER names them in database.yml. Tests of both see what the other writes.')
        end

        # A database that the user has named for a worker is used and not replaced if they made it, or
        # if another run is using it. It may hold more than the template, but what it lacks would fail
        # tests in that worker only.
        def check_complete(name, foreign)
          missing, = lacking(name, foreign)
          return true unless missing

          raise Error, <<~MESSAGE
            #{name}, which TEST_ENV_NUMBER names in database.yml, is not up to date. It lacks what is in #{@template}:
              #{missing.join(' ')}
            #{foreign ? FOREIGN : { false => BUSY_ELSEWHERE, nil => PERHAPS_BUSY }.fetch(@alone)}
          MESSAGE
        end

        # Versions of migrations, or else columns. Tests of another run may have made tables in the template,
        # which one of its workers uses. So of a copy of ours, complete when that run began, only the
        # versions are asked for if there are any.
        def lacking(name, foreign)
          @shape ||= session(@template) { |session| [versions(session), columns(session)] }
          versions, columns = session(name) { |session| [versions(session), columns(session)] }
          missing = @shape.first - versions
          foreign || @shape.first.empty? ? missing + (@shape.last - columns) : missing
        end

        def missing_beside_another_run(name)
          raise Error, "#{name}, which TEST_ENV_NUMBER names in database.yml, is not there.\n#{BUSY_ELSEWHERE}"
        end

        def refuse(name)
          raise Error, "#{name} is there, and is not a copy that fast_rspec has made of #{@template}. It is left as " \
                       'it is: rename it, or drop it if nobody needs it.'
        end
      end
    end
  end
end
