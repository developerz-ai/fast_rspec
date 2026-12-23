# frozen_string_literal: true

require 'json'

module FastRspec
  module Isolation
    module Databases
      # A test may drop a clone and make it again, as Rails' `db:test:prepare` does. The new one is this
      # run's as well, but afterwards nobody could tell who made it. So it is signed by the process that
      # makes it, right then: the worker, or a subprocess of a test if that loads fast_rspec, too, as an
      # app does with Bundler.require. What a subprocess has to know is in the environment.
      module Remade
        VARIABLE = 'FAST_RSPEC_CLONES'

        # For the servers' adapters. This fails if there is a database by the name.
        module Server
          def create_database(name, *)
            super.tap { Remade.sign_database(self, name.to_s) }
          end
        end

        # For SQLite's, where a file is made by connecting to it.
        module File
          def new_client(config, *)
            file = Remade.create_file(config) or return super

            super.tap { |client| SQLite.sign(client, file) }
          end
        end

        @clones = []

        class << self
          # `clones` are what Clones#signatures says of a worker's.
          def install(clones)
            @clones |= clones
            ENV[VARIABLE] = JSON.generate(@clones) unless Isolation.threads? || @clones.empty?
            hook
          end

          # In a subprocess.
          def resume
            @clones = JSON.parse(ENV.fetch(VARIABLE))
            hook
          rescue JSON::ParserError
            nil # somebody else's variable
          end

          def sign_database(connection, name)
            engine = Databases.engine_for(connection.pool.db_config.adapter)
            candidates = @clones.select { |of, _server, clone, _label| of == engine.name && clone == name }
            return if candidates.empty?

            session = ActiveRecordStore::Connector::Session.new(connection)
            server = engine.server_id(session)
            _, _, _, label = candidates.find { |_, known, _, _| known == server }
            engine.sign(session, name, label) if label
          rescue StandardError => e
            Isolation.debug("#{name} is without a mark: #{e.message}")
          end

          # Nil unless a clone is missing and this has made its file. Empty, which is a database to SQLite.
          def create_file(config)
            return if config[:readonly] || SQLite.memory?(config[:database])

            file = SQLite.path(config[:database])
            return unless @clones.any? { |engine, _server, clone, _label| engine == SQLite.name && clone == file }

            ::File.new(file, ::File::WRONLY | ::File::CREAT | ::File::EXCL, 0o644).close
            file
          rescue SystemCallError
            nil # it is there, or its directory is not
          end

          private

          def hook
            return if @hooked

            @hooked = true
            Adapters.each do |adapter, engine|
              engine == SQLite ? adapter.singleton_class.prepend(File) : adapter.prepend(Server)
            end
          end
        end
      end
    end
  end
end
