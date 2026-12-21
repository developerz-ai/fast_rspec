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

        # Commands are rewritten in place because redis-client sends the array it was called
        # with, not the one a middleware yields.
        def call(command, _config)
          namespace = Redis.namespace
          restore = namespace ? namespace.apply(command, client) : confine(command)
          reply = yield(command)
          restore ? namespace.strip(reply) : reply
        end

        def call_pipelined(commands, _config)
          namespace = Redis.namespace
          restore = commands.map { |command| namespace ? namespace.apply(command, client) : confine(command) }
          replies = yield(commands)
          restore.any? ? namespace.strip(replies) : replies
        end

        private

        # Keeps commands from reaching beyond the worker's logical database. Never touches
        # replies, hence false.
        def confine(command)
          return false unless Redis.database

          case command.first
          when /\Aflushall\z/i then command[0] = 'FLUSHDB'
          when /\Aselect\z/i then command[1] = Redis.database.to_s unless command.frozen?
          end
          false
        end
      end
    end
  end
end
