# frozen_string_literal: true

require 'monitor'

module FastRspec
  module Isolation
    module Redis
      # A worker's keys on one server: prefixes them in commands and takes the prefix off again
      # where replies name keys.
      class Namespace
        START = 'fast_rspec:'

        # What a killed worker leaves would stay for good. So a prefix is entered here, in every
        # database it is used in, before its first key, and struck out with its last. Entries that
        # are older than any run get cleared away by the next one.
        LIST = 'fast_rspec:namespaces'
        PREFIX = /\A#{START}\h{12}:\z/
        LONGEST_RUN = 86_400 # seconds

        # Commands that work on the whole keyspace, in terms of the namespace's part of it.
        KEYSPACE = %w[KEYS SCAN DBSIZE RANDOMKEY FLUSHDB].freeze

        # Where a reply names keys: its first element is one, or a stream reply is keyed by them.
        KEY_REPLIES = {
          'XREAD' => :streams, 'XREADGROUP' => :streams
        }.merge(%w[BLPOP BRPOP BZPOPMIN BZPOPMAX LMPOP BLMPOP ZMPOP BZMPOP].to_h { |name| [name, :first] }).freeze

        # What SORT gives patterns of keys to.
        PATTERNS = %w[BY GET].freeze

        def initialize(prefix, link)
          @prefix = prefix
          @link = link
          @scripts = Scripts.new(prefix)
          @databases = {}.freeze
          @lock = Monitor.new
        end

        # Rewrites a command in place that is sent on a connection to this database. Returns what
        # the app is to get for a reply, if that is something else than what the server says.
        def apply(name, command, database)
          enter(database)
          return @scripts.apply(name, command) if Scripts::COMMANDS.include?(name)

          case name
          when *KEYSPACE then command.replace(@scripts.running(command))
          when 'FLUSHALL' then command.replace(Scripts.emptying(@prefix, @databases.keys))
          when 'SWAPDB' then swap(command)
          else rename_keys(name, command)
          end
          nil
        end

        # Takes the prefix off the keys a reply names, and off nothing else: values may well
        # start with it too.
        def strip(name, reply)
          case [KEY_REPLIES[name], reply]
          in [:first, [String => key, *rest]] then [unprefix(key), *rest]
          in [:streams, Hash] then reply.transform_keys { |key| unprefix(key) } # RESP3
          in [:streams, Array] then reply.map { |key, entries| [unprefix(key), entries] }
          else reply
          end
        end

        def clear
          @link.call(*Scripts.emptying(@prefix, @databases.keys, leave: true))
          @link.close
        end

        private

        def enter(database)
          return if @databases.key?(database)

          @lock.synchronize do
            next if @databases.key?(database)

            now = Time.now.to_i
            @link.ask_in(database, ['ZADD', LIST, now.to_s, @prefix])
            remove_leftovers(database, now - LONGEST_RUN)
            @databases = @databases.merge(database => true).freeze
          end
        end

        def remove_leftovers(database, time)
          entries = @link.ask_in(database, ['ZRANGEBYSCORE', LIST, '-inf', time.to_s]).first
          Array(entries).grep(PREFIX).each { |prefix| @link.ask(*Scripts.emptying(prefix, leave: true)) }
        end

        def rename_keys(name, command)
          KeyPositions.of(command, @link).each { |index| command[index] = "#{@prefix}#{command[index]}" }
          case name
          when 'SORT', 'SORT_RO' then rename_patterns(command)
          when 'MOVE' then enter_named(command[2])
          when 'COPY' then enter_named(command[4]) if command[3]&.casecmp?('DB')
          end
        end

        # BY and GET are followed by a pattern of keys, unless that has no asterisk.
        def rename_patterns(command)
          (2...(command.size - 1)).each do |index|
            next unless PATTERNS.include?(command[index].upcase) && command[index + 1].include?('*')

            command[index + 1] = "#{@prefix}#{command[index + 1]}"
          end
        end

        def swap(command)
          command[1, 2].each { |database| enter_named(database) }
          command.replace(Scripts.swapping(@prefix, *command[1, 2])) if command.size == 3
        end

        # A database a command names, if it is one. The server tells the app what is wrong with others.
        def enter_named(argument)
          database = Integer(argument, 10, exception: false)
          enter(database) if database
        end

        def unprefix(key) = key.delete_prefix(@prefix)
      end
    end
  end
end
