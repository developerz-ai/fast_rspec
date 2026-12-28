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

        # In the worker: clean copies of the templates.
        def provision(id)
          engines.each { |engine| engine.admit(id) } unless Isolation.threads?
          @lock.synchronize { make(engines.reject { |engine| engine.user_name(id) }, id) }
        end

        # The names of a worker's databases, by key.
        def names(id) = @names[id] ||= @engines.transform_values { |engine| engine.name(id) }

        # What a worker has for a MySQL database on the same server as the one with this key. That may have no
        # clone itself: then the block asks its server who it is, as one server has many addresses, and another
        # may have a database of that name.
        def neighbour(key, database, id)
          near = engines.grep(Mysql).select { |engine| engine.place == engine.place(database) }
          return if near.empty?

          server = @engines[key]&.server || [Mysql.name, *yield]
          near.find { |engine| engine.server == server }&.name(id)
        end

        # Whether the URL in a variable leads to the server of the database with this key, which has another address.
        # Asked in the parent, once for all workers.
        def same_server?(variable, url, key)
          (@reached ||= {}).fetch([url, engine = @engines[key]]) do |address|
            @reached[address] = engine.reached_by?(url)
          rescue StandardError, LoadError => e # one without the adapter that the URL names
            reason = e.message.lines.first.to_s.chomp.chomp('.').sub(url, 'its URL') # which may have a password
            warn("fast_rspec: #{variable} leads to #{key.last} by another address than the app's configuration, and " \
                 "nothing tells whether that is the same server: #{reason}. The variable stays as it is.")
            @reached[address] = false
          end
        end

        # Whether a server of ours did not have a database of this name when the run began.
        def made_since?(kind, parameters, name)
          _, engine = @engines.find { |key, of| of.is_a?(kind) && KeptConnections.same_server?(key, parameters) }
          engine && !engine.there?(name)
        end

        # What tells whether a database is one of a worker's clones, and what to sign it with if a test
        # has made it again: engine, server, name and label.
        def signatures(id)
          engines.filter_map do |engine|
            name = engine.place(engine.name(id))
            [engine.class.name, engine.server.drop(1), name, engine.label(name)] unless name == engine.place
          end
        end

        # In the parent, when the workers are gone.
        def strangers = engines.flat_map { |engine| engine.strangers(@workers) }

        # Likewise.
        def discard = engines.each { |engine| engine.discard(@workers) }

        # By the worker when it leaves, or for one that could not.
        def release(id)
          @lock.synchronize { engines.each { |engine| engine.release(id) unless engine.user_name(id) } }
        end

        private

        def engines = @engines.values.uniq

        # Of files there is nothing to say: their copies are made for every run anyway.
        def mention_obstacle
          reason = "there is no place for the lock by which runs know of each other (#{Runs.obstacle})."
          own, named = [:unlisted?.to_proc, ->(engine) { engine.user_name(0) }].map do |kind|
            engines.select(&kind).map { |engine| engine.name(0) }.join(', ')
          end
          unless own.empty?
            Runner.say("#{reason} This one makes databases that no other uses, #{own} and so on, and drops them at " \
                       'its end, which takes longer than to use them again.')
          end
          return if named.empty?

          Runner.say("#{reason} Should another be using #{named}, as TEST_ENV_NUMBER names it in database.yml, tests " \
                     'of both see what the other writes.')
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
