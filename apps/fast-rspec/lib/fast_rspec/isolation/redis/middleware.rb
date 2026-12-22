# frozen_string_literal: true

module FastRspec
  module Isolation
    module Redis
      # Hooks into redis-client, which the redis gem (5+), Sidekiq and others are built on.
      # Clients created before the workers existed are covered too: the database is chosen when
      # a client connects, and no connection survives the fork.
      module Middleware
        module SelectDatabase
          def connection_prelude
            database = Redis.database
            return super unless database

            super.reject { |command| command.first == 'SELECT' } << ['SELECT', database.to_s]
          end
        end

        def self.install
          ::RedisClient.register(self)
          [::RedisClient::Config, ::RedisClient::SentinelConfig].each { |config| config.prepend(SelectDatabase) }
        end

        # Commands that reach into another logical database, where isolation cannot follow, or
        # that put the connection back on database 0.
        ACROSS_DATABASES = %w[SWAPDB MOVE RESET].freeze

        # Commands are rewritten in place because redis-client sends the array it was called
        # with, not the one a middleware yields.
        def call(command, _config)
          namespace = Redis.namespace
          name = isolate(command, namespace)
          reply = yield(command)
          namespace ? namespace.strip(name, reply) : reply
        end

        def call_pipelined(commands, _config)
          namespace = Redis.namespace
          names = commands.map { |command| isolate(command, namespace) }
          replies = yield(commands)
          namespace ? namespace.strip_all(names, replies) : replies
        end

        private

        def isolate(command, namespace)
          return unless namespace || Redis.database

          refuse_other_databases(command)
          namespace ? namespace.apply(command, client) : confine(command)
        end

        def refuse_other_databases(command)
          name = command.first.upcase
          across = ACROSS_DATABASES.include?(name) ||
                   (name == 'COPY' && command.drop(3).any? { |argument| argument.casecmp?('DB') })
          raise Isolation::Error, "#{name} would reach beyond the worker's own Redis database" if across
        end

        # Keeps commands from reaching beyond the worker's logical database.
        def confine(command)
          case command.first
          when /\Aflushall\z/i then command[0] = 'FLUSHDB'
          when /\Aselect\z/i then command[1] = Redis.database.to_s unless command.frozen?
          end
        end
      end
    end
  end
end
