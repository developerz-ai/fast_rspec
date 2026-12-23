# frozen_string_literal: true

module FastRspec
  module Isolation
    module Databases
      # The template databases of a run and the clones made of them. Configurations that lead
      # to one database (a primary and its replica, `localhost` and `127.0.0.1`, Active Record and
      # Sequel) share its clone.
      class Clones
        def initialize
          @engines = {}
          @names = {}
          @lock = Mutex.new
        end

        # In the parent, while the template can still be connected to. The block gives the user's
        # name for a worker's database, or nil.
        def register(key, connector, template, rows: true, &namer)
          engine = @engines[key] || engine(key.first, connector, template, rows) or return
          engine.named_by(&namer) if namer
          @engines[key] = engine
        end

        def known?(key) = @engines.key?(key)

        # In the parent, with all templates registered: their names are not for clones. In the same order
        # in every run, as one may have to wait for another.
        def claim(workers)
          @workers = workers
          engines.sort_by { |engine| engine.identity.inspect }.each { |engine| engine.claim(workers, engines) }
          mention_obstacle if Runs.obstacle
        end

        # Databases the user named: made when missing, renewed when they are ours and outdated. In
        # the parent, because the first worker's database may be the template itself, which cannot be
        # copied once that worker is connected to it.
        def create_user_named(workers)
          workers.times do |id|
            make(engines.select { |engine| engine.user_name(id) && !engine.ready?(id) }, id)
          end
        end

        # Lets other runs go on that wait for those.
        def share = engines.each(&:share)

        # In the worker: clean copies of the templates. A run with no ownership lock has no clones of
        # its own, so nothing is copied and no derived name is handed to a worker.
        def provision(id) = @lock.synchronize { make(usable(id), id) }

        # The names of a worker's databases, by key.
        def names(id) = @names[id] ||= @engines.transform_values { |engine| engine.name(id) if usable?(engine, id) }

        # What a worker has for a database on the same server as the one with this key, which may have no clone
        # itself: then the server is known by its address, or not at all. Another may have one of that name.
        def neighbour(key, database, id)
          home = @engines[key] || @engines.find { |known, _engine| known[0..3] == key[0..3] }&.last or return

          usable(id).find { |engine| engine.server == home.server && engine.place == engine.place(database) }&.name(id)
        end

        # What tells whether a database is one of a worker's clones, and what to sign it with if a test
        # has made it again: engine, server, name and label.
        def signatures(id)
          usable(id).filter_map do |engine|
            name = engine.place(engine.name(id))
            [engine.class.name, engine.server.drop(1), name, engine.label(name)] unless name == engine.place
          end
        end

        # In the parent, when the workers are gone.
        def strangers = usable(0).flat_map { |engine| engine.strangers(@workers) }

        # Likewise.
        def discard = usable(0).each { |engine| engine.discard(@workers) }

        # By the worker when it leaves, or for one that could not.
        def release(id)
          @lock.synchronize { usable(id).each { |engine| engine.release(id) unless engine.user_name(id) } }
        end

        private

        def engines = @engines.values.uniq

        # A clone can only be used by a run that owns its lock. A database the user named is not a
        # clone, and stays usable.
        def usable?(engine, id) = engine.user_name(id) || engine.locked?

        def usable(id) = engines.select { |engine| usable?(engine, id) }

        # Of files there is nothing to say: their copies are made for every run anyway.
        def mention_obstacle
          reason = "there is no place for the lock by which runs know of each other (#{Runs.obstacle})."
          blocked, named = engines.partition { |engine| !engine.locked? }.map do |group|
            group.map { |engine| engine.user_name(0) || engine.template_name }.uniq.join(', ')
          end
          unless blocked.empty?
            Runner.say("#{reason} Clone databases are not made or used: #{blocked}. Tests that need them fail; " \
                       'give the run a writable temporary directory to isolate them.')
          end
          return if named.empty?

          Runner.say("#{reason} Should another be using #{named}, as TEST_ENV_NUMBER names it in database.yml, " \
                     'tests of both see what the other writes.')
        end

        def engine(adapter, connector, template, rows)
          engine_class = Databases.engine_for(adapter)
          return Isolation.debug("#{adapter} databases are shared by all workers") unless engine_class

          template = engine_class.default_name(connector) if template.empty?
          return Isolation.debug("#{adapter} connections without a database are shared") unless template

          engine = engine_class.new(connector, template, rows: rows).tap(&:prepare)
          @engines.each_value.find { |known| known.identity == engine.identity } || engine
        end

        # One database may need another: a view of MySQL can read from several, over and over.
        def make(engines, id)
          engines.each { |engine| engine.provision(id) }
          failures = nil
          until (left = engines.flat_map { |engine| engine.finish(id) }).empty?
            raise left.first if failures == left.size

            failures = left.size
          end
        end
      end
    end
  end
end
