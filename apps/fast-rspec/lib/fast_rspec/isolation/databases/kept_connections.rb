# frozen_string_literal: true

module FastRspec
  module Isolation
    module Databases
      # A connection that a suite keeps in a constant, or a library has memoized, was closed before the
      # workers began. It opens again with the settings it was made with, which are the template's. In
      # a forked worker they are exchanged for those of its clone. Threads share the object, which
      # cannot lead to several databases: there it says so.
      module KeptConnections
        @adapters = []

        class << self
          def install(adapters, clones)
            @clones = clones
            (adapters - @adapters).each do |adapter|
              @adapters << adapter
              client = ::ActiveRecord::ConnectionAdapters.resolve(adapter)
              client.singleton_class.prepend(reopening(adapter)) if client.respond_to?(:new_client)
            end
          end

          # The parameters to connect with, those of Active Record or of the pg gem.
          def lead(adapter, parameters)
            return parameters unless Isolation.threads? ? WorkerHandler.current : Runner.worker_id

            option = parameters.key?(:dbname) ? :dbname : :database
            key, name = @clones.names(Runner.worker_id).find { |known, _| same?(known, adapter, parameters, option) }
            return parameters if key.nil? || name == key.last
            return parameters.merge(option => sqlite?(adapter) ? SQLite.path(name) : name) unless Isolation.threads?

            raise Error, "a connection from before the workers started leads to #{key.last} itself, not to the copy " \
                         'of this worker. Worker threads share the object that it is kept in: ask ' \
                         '`ActiveRecord::Base.connection` for one each time.'
          end

          private

          def reopening(adapter)
            Module.new do
              define_method(:new_client) { |parameters| super(KeptConnections.lead(adapter, parameters)) }
            end
          end

          def same?(key, adapter, parameters, option)
            kind, host, port, socket, name = key
            return false unless kind == adapter
            return SQLite.path(name) == SQLite.path(parameters[option]) if sqlite?(adapter)

            # The adapter for Trilogy drops a host when there is a socket.
            return false if parameters[option] != name

            socket ? parameters[:socket] == socket : [parameters[:host], parameters[:port]&.to_i] == [host, port]
          end

          def sqlite?(adapter) = Databases.engine_for(adapter) == SQLite
        end
      end
    end
  end
end
