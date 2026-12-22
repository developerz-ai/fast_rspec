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

        # Where a reply names keys: it is one, each of its elements is one, its first element
        # is one, the second element of a SCAN reply lists them, or a stream reply is keyed by them.
        KEY_REPLIES = {
          'RANDOMKEY' => :key, 'KEYS' => :each, 'SCAN' => :scan, 'XREAD' => :streams, 'XREADGROUP' => :streams
        }.merge(%w[BLPOP BRPOP BZPOPMIN BZPOPMAX LMPOP BLMPOP ZMPOP BZMPOP].to_h { |name| [name, :first] }).freeze

        def initialize(prefix)
          @prefix = prefix
          @servers = {}.compare_by_identity
          @lock = Mutex.new
        end

        # Rewrites the command in place; returns its name, which `strip` needs. A command that is
        # sent again after a reconnect arrives here twice, so what has a prefix is left alone.
        def apply(command, client)
          name = command.first.upcase
          return name if KeyPositions::WITHOUT_KEYS.include?(name)

          remember(client)
          if (script = KEYSPACE[name]) then command.replace(['EVAL', script, '0', "#{@prefix}*"])
          elsif name == 'KEYS' then command[1] = add(command[1])
          elsif name == 'SCAN' then scan(command)
          else KeyPositions.of(command, client).each { |index| command[index] = add(command[index]) }
          end
          name
        end

        # Takes the prefix off the keys a reply names, and off nothing else: values may well
        # start with it too.
        def strip(name, reply)
          case [KEY_REPLIES[name], reply]
          in [:key, String] then unprefix(reply)
          in [:each, Array] then reply.map { |key| unprefix(key) }
          in [:scan, [cursor, Array => keys]] then [cursor, keys.map { |key| unprefix(key) }]
          in [:first, [String => key, *rest]] then [unprefix(key), *rest]
          in [:streams, Hash | Array] then streams(reply)
          else reply
          end
        end

        # A transaction's replies all come with its EXEC, in the order its commands were queued.
        def strip_all(names, replies)
          queued = nil
          names.zip(replies).map do |name, reply|
            case name
            when 'MULTI' then queued = []
            when 'DISCARD' then queued = nil
            when 'EXEC' then reply = strip_queued(queued, reply).tap { queued = nil }
            else queued ? queued << name : reply = strip(name, reply)
            end
            reply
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

        def unprefix(key) = key.delete_prefix(@prefix)

        # RESP3 answers with a hash, RESP2 with pairs.
        def streams(reply)
          return reply.transform_keys { |key| unprefix(key) } if reply.is_a?(Hash)

          reply.map { |key, entries| [unprefix(key), entries] }
        end

        def strip_queued(names, replies)
          names && replies.is_a?(Array) ? replies.zip(names).map { |reply, name| strip(name, reply) } : replies
        end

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
