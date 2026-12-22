# frozen_string_literal: true

module FastRspec
  module Isolation
    module Databases
      # The template databases of a run and the clones made of them. Configurations that lead
      # to one database (a primary and its replica) share its clone.
      class Clones
        def initialize
          @engines = {}
          @provisioned = {}
          @lock = Mutex.new
        end

        # In the parent, while the template can still be connected to.
        def register(key, connector, template, rows: true)
          engine_class = Databases.engine_for(key.first)
          return Isolation.debug("#{key.first} databases are shared by all workers") unless engine_class

          @engines[key] ||= engine_class.new(connector, template, Runs.number(key), rows: rows).tap(&:prepare)
        end

        def known?(key) = @engines.key?(key)

        # In the worker: a clean copy of the template; returns the name to connect to.
        def provision(key, id)
          @lock.synchronize do
            @provisioned[[key, id]] ||= @engines.fetch(key).provision(id)
          end
        end

        def release(id)
          @lock.synchronize do
            names = @provisioned.select { |(_key, worker), _name| worker == id }
            names.each do |(key, _worker), name|
              @engines.fetch(key).release(name)
              @provisioned.delete([key, id])
            end
          end
        end

        # A database the user named: made from the template when it is missing or outdated,
        # otherwise left exactly as the user prepared it.
        def ensure_named(key, name) = @engines.fetch(key).ensure_named(name)
      end
    end
  end
end
