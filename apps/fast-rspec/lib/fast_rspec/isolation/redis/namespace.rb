# frozen_string_literal: true

module FastRspec
  module Isolation
    module Redis
      # Prefixes the keys in commands and takes the prefix off again where replies name keys.
      # Pub/sub channels are left alone, as they are with logical databases.
      class Namespace
        CLEAR = "for _, key in ipairs(redis.call('KEYS', ARGV[1])) do redis.call('DEL', key) end " \
                "return redis.status_reply('OK')"
        COUNT = "return #redis.call('KEYS', ARGV[1])"
        ANY_KEY = "return redis.call('KEYS', ARGV[1])[1] or false"

        # Commands that work on the whole keyspace, in terms of the worker's part of it.
        KEYSPACE = { 'FLUSHDB' => CLEAR, 'FLUSHALL' => CLEAR, 'DBSIZE' => COUNT, 'RANDOMKEY' => ANY_KEY }.freeze

        REPLIES_WITH_KEYS = %w[
          KEYS SCAN RANDOMKEY BLPOP BRPOP BZPOPMIN BZPOPMAX LMPOP BLMPOP ZMPOP BZMPOP XREAD XREADGROUP
        ].freeze

        def initialize(prefix)
          @prefix = prefix
          @servers = {}.compare_by_identity
          @lock = Mutex.new
        end

        # Rewrites the command in place; true when the reply will name keys. A command that is
        # sent again after a reconnect arrives here twice, so what has a prefix is left alone.
        def apply(command, client)
          name = command.first.upcase
          return false if KeyPositions::WITHOUT_KEYS.include?(name)

          remember(client)
          if (script = KEYSPACE[name]) then command.replace(['EVAL', script, '0', "#{@prefix}*"])
          elsif name == 'KEYS' then command[1] = add(command[1])
          elsif name == 'SCAN' then scan(command)
          else KeyPositions.of(command, client).each { |index| command[index] = add(command[index]) }
          end
          REPLIES_WITH_KEYS.include?(name)
        end

        def strip(reply)
          case reply
          when String then reply.delete_prefix(@prefix)
          when Array then reply.map { |element| strip(element) }
          when Hash then reply.to_h { |key, value| [strip(key), strip(value)] }
          else reply
          end
        end

        # Leaves nothing behind in the database the workers shared.
        def clear
          @servers.each_key do |config|
            client = config.new_client
            client.call_v(['EVAL', CLEAR, '0', "#{@prefix}*"])
            client.close
          end
        end

        private

        def add(key) = key.start_with?(@prefix) ? key : "#{@prefix}#{key}"

        def scan(command)
          match = command.index { |argument| argument.casecmp?('MATCH') }
          match ? command[match + 1] = add(command[match + 1]) : command.push('MATCH', "#{@prefix}*")
        end

        def remember(client)
          config = client.config
          @lock.synchronize { @servers[config] = true } unless @servers.key?(config)
        end
      end
    end
  end
end
