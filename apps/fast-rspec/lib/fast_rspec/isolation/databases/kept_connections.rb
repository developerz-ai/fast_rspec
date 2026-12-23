# frozen_string_literal: true

module FastRspec
  module Isolation
    module Databases
      # A connection that a suite keeps in a constant, or a library has memoized, was closed before the
      # workers began. It opens again with the settings it was made with, which are the template's. In
      # a forked worker they are exchanged for those of its clone. Threads share the object, which
      # cannot lead to several databases: there it says so.
      module KeptConnections
        class << self
          def install(clones)
            @clones = clones
            return if @installed

            @installed = true
            Adapters.each { |adapter, engine| adapter.singleton_class.prepend(reopening(engine)) }
          end

          # The parameters to connect with, those of Active Record or of the pg gem.
          def lead(engine, parameters)
            return parameters unless booted?

            key, name = @clones.names(Runner.worker_id).find { |known, _name| leads_to?(known, engine, parameters) }
            return parameters if key.nil? || name == key[4]
            unless Isolation.threads?
              return parameters.merge(option(engine) => engine == SQLite ? SQLite.path(name) : name)
            end

            raise Error, "a connection from before the workers started leads to #{key[4]} itself, not to the copy " \
                         'of this worker. Worker threads share the object that it is kept in: ask ' \
                         '`ActiveRecord::Base.connection` for one each time.'
          end

          # Whether the parameters are of the database with this key.
          def leads_to?(key, engine, parameters)
            adapter, _host, _port, _socket, name = key
            return false unless Databases.engine_for(adapter) == engine

            given = parameters[option(engine)] || parameters[:database] # JDBC calls it that everywhere
            return SQLite.same?(name, given) if engine == SQLite

            given.to_s == name.to_s && same_server?(key, parameters)
          end

          # The adapter for Trilogy drops a host when there is a socket.
          def same_server?(key, parameters)
            _, host, port, socket = key
            socket ? parameters[:socket] == socket : [parameters[:host], parameters[:port]&.to_i] == [host, port]
          end

          # Until then the connections are ours, for making the worker's clones.
          def booted? = Isolation.threads? ? WorkerHandler.current : Runner.worker_id

          def option(engine) = engine == Postgresql ? :dbname : :database

          private

          def reopening(engine)
            Module.new do
              define_method(:new_client) do |parameters, *adapter| # which JDBC wants to know
                known = !KeptConnections.booted? || Newcomers.known?(engine, parameters)
                client = super(KeptConnections.lead(engine, parameters), *adapter)
                Newcomers.report(parameters[KeptConnections.option(engine)]) unless known
                client
              end
            end
          end
        end
      end
    end
  end
end
