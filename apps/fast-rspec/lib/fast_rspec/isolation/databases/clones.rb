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

        # In the parent, with all templates registered: their names are not for clones.
        def claim(workers) = engines.each { |engine| engine.claim(workers, engines) }

        # Databases the user named: made when missing, renewed when they are ours and outdated. In
        # the parent, because the first worker's database may be the template itself, which cannot be
        # copied once that worker is connected to it.
        def create_user_named(workers)
          workers.times do |id|
            make(engines.select { |engine| engine.user_name(id) && !engine.ready?(id) }, id)
          end
        end

        # In the worker: clean copies of the templates.
        def provision(id) = @lock.synchronize { make(engines.reject { |engine| engine.user_name(id) }, id) }

        # The names of a worker's databases, by key.
        def names(id) = @names[id] ||= @engines.transform_values { |engine| engine.name(id) }

        # By the worker when it leaves, or for one that could not.
        def release(id)
          @lock.synchronize { engines.each { |engine| engine.release(id) unless engine.user_name(id) } }
        end

        private

        def engines = @engines.values.uniq

        def engine(adapter, connector, template, rows)
          engine_class = Databases.engine_for(adapter)
          return Isolation.debug("#{adapter} databases are shared by all workers") unless engine_class
          return Isolation.debug("a #{adapter} database without a name is shared") if engine_class.nameless?(template)

          engine = engine_class.new(connector, template, rows: rows).tap(&:prepare)
          @engines.each_value.find { |known| known.identity == engine.identity } || engine
        end

        # One database may need another: a view of MySQL can read from several, over and over.
        def make(engines, id)
          engines.each do |engine|
            engine.provision(id)
            engine.made << id
          end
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
