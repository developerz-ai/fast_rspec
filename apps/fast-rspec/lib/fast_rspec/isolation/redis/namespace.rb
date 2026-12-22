# frozen_string_literal: true

module FastRspec
  module Isolation
    module Redis
      # Prefixes the keys in commands and takes the prefix off again where replies name keys. What a
      # script makes of other names than those it is given in KEYS cannot be seen from here.
      class Namespace
        START = 'fast_rspec:'
        # The part of a key that says whose it is.
        OWNER = /\A#{START}(\d+):/

        # ARGV is a list of databases and patterns.
        EMPTY = <<~LUA
          for i = 1, #ARGV, 2 do
            redis.call('SELECT', ARGV[i])
            if ARGV[i + 1] == '*' then
              redis.call('FLUSHDB')
            else
              for _, key in ipairs(redis.call('KEYS', ARGV[i + 1])) do redis.call('DEL', key) end
            end
          end
          return redis.status_reply('OK')
        LUA
        CLEAR = "for _, key in ipairs(redis.call('KEYS', ARGV[1])) do redis.call('DEL', key) end " \
                "return redis.status_reply('OK')"
        COUNT = "return #redis.call('KEYS', ARGV[1])"
        ANY_KEY = "return redis.call('KEYS', ARGV[1])[1] or false"

        # Commands that work on the whole keyspace, in terms of the namespace's part of it.
        KEYSPACE = { 'FLUSHDB' => CLEAR, 'DBSIZE' => COUNT, 'RANDOMKEY' => ANY_KEY }.freeze

        # Where a reply names keys: it is one, each of its elements is one, its first element
        # is one, the second element of a SCAN reply lists them, or a stream reply is keyed by them.
        KEY_REPLIES = {
          'RANDOMKEY' => :key, 'KEYS' => :each, 'SCAN' => :scan, 'XREAD' => :streams, 'XREADGROUP' => :streams
        }.merge(%w[BLPOP BRPOP BZPOPMIN BZPOPMAX LMPOP BLMPOP ZMPOP BZMPOP].to_h { |name| [name, :first] }).freeze

        # What SORT gives patterns of keys to.
        PATTERNS = %w[BY GET].freeze

        def self.emptying(patterns) = ['EVAL', EMPTY, '0', *patterns]

        def initialize(prefix, link)
          @prefix = prefix
          @link = link
        end

        def pattern = "#{@prefix}*"

        def add(key) = "#{@prefix}#{key}"

        # Rewrites the command in place.
        def apply(name, command)
          return if KeyPositions::WITHOUT_KEYS.include?(name)

          if (script = KEYSPACE[name]) then command.replace(['EVAL', script, '0', pattern])
          elsif name == 'KEYS' then command[1] = add(command[1])
          elsif name == 'SCAN' then scan(command)
          else
            KeyPositions.of(command, @link).each { |index| command[index] = add(command[index]) }
            sort(command) if name.start_with?('SORT')
          end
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

        private

        def unprefix(key) = key.delete_prefix(@prefix)

        # RESP3 answers with a hash, RESP2 with pairs.
        def streams(reply)
          return reply.transform_keys { |key| unprefix(key) } if reply.is_a?(Hash)

          reply.map { |key, entries| [unprefix(key), entries] }
        end

        def scan(command)
          match = command.index { |argument| argument.casecmp?('MATCH') }
          match ? command[match + 1] = add(command[match + 1]) : command.push('MATCH', pattern)
        end

        # Its BY and GET are patterns of keys, unless they have no asterisk.
        def sort(command)
          (2...(command.size - 1)).each do |index|
            next unless PATTERNS.include?(command[index].upcase) && command[index + 1].include?('*')

            command[index + 1] = add(command[index + 1])
          end
        end
      end
    end
  end
end
