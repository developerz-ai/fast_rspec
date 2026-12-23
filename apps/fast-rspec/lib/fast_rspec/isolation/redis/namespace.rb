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
        # database it is used in, before its first key, and struck out with its last. The score is
        # the time, renewed for as long as the worker lives.
        LIST = 'fast_rspec:namespaces'
        PREFIX = /\A#{START}\h{12}:\z/
        ABANDONED = 86_400 # seconds
        RENEWAL = 600

        # Tests change the time and stub the method, or count on what it returns next.
        CLOCK = Process.method(:clock_gettime)

        # Keys that the server looks at in one go, which takes it a few milliseconds.
        PAGE = 10_000

        # Commands that work on the whole keyspace, in terms of the namespace's part of it.
        KEYSPACE = %w[KEYS SCAN DBSIZE RANDOMKEY FLUSHDB].freeze
        # Without these the server says what is missing.
        ARGUMENTS = { 'KEYS' => 2, 'SCAN' => 2 }.freeze

        # Where a reply names keys: its first element is one, or a stream reply is keyed by them.
        KEY_REPLIES = {
          'XREAD' => :streams, 'XREADGROUP' => :streams
        }.merge(%w[BLPOP BRPOP BZPOPMIN BZPOPMAX LMPOP BLMPOP ZMPOP BZMPOP].to_h { |name| [name, :first] }).freeze

        # What SORT gives patterns of keys to.
        PATTERNS = %w[BY GET].freeze

        FLUSHED = 'something has emptied a Redis database while the tests ran, their keys included: a run in one ' \
                  'process beside this one, for instance, whose keys have no prefix, or a program that a test starts.'

        def initialize(prefix, link)
          @prefix = prefix
          @link = link
          @scripts = Scripts.new(prefix)
          @key_positions = KeyPositions.new(link)
          @databases = {}.freeze # with whether the prefix is entered there
          @renewed = clock
          @lock = Monitor.new
        end

        # Rewrites a command in place that is sent on a connection to one of these databases. Returns
        # what the app is to get for a reply, if that is something else than what the server says.
        def apply(name, command, databases)
          databases.each { |database| enter(database) }
          renew
          return @scripts.apply(name, command) if Scripts::COMMANDS.include?(name)

          case name
          when *KEYSPACE then command.replace(@scripts.running(command)) if command.size >= ARGUMENTS.fetch(name, 1)
          when 'FLUSHALL' then command.replace(flushing(command))
          when 'SWAPDB' then swap(command)
          else rename_keys(name, command)
          end
          nil
        end

        # Takes the prefix off the keys a reply names, and off nothing else: values may well
        # start with it too.
        def strip(name, reply)
          case [KEY_REPLIES[name], reply]
          in [_, Exception] then strip_error(reply)
          in [:first, [String => key, *rest]] then [unprefix(key), *rest]
          in [:streams, Hash] then reply.transform_keys { |key| unprefix(key) } # RESP3
          in [:streams, Array] then reply.map { |key, entries| [unprefix(key), entries] }
          else reply
          end
        end

        # An error like the one given, that names keys as the app does.
        def strip_error(error)
          text = error.to_s
          text.include?(@prefix) ? error.exception(text.gsub(@prefix, '')) : error
        end

        # Shows the runs that come later that this one is still under way.
        def renew
          return unless due?

          @lock.synchronize do
            next unless due?

            @renewed = clock
            time = sign
            entered = @databases.select { |_database, listed| listed }.keys
            again = entered.map { |database| @link.ask_in(database, 'ZADD', LIST, time.to_s, @prefix) }
            Redis.mention(:flushed, FLUSHED) if again.include?(1)
          end
        rescue *Redis.errors
          nil # there is time for another attempt
        end

        def clear
          struck_out = remove(@prefix)
          Redis.mention(:flushed, FLUSHED) if @databases.any? { |database, listed| listed && struck_out[database] != 1 }
        ensure
          @link.close
        end

        private

        # Back in time is as good as forth, for CLOCK may be that of a library that changes it.
        def due? = (clock - @renewed).abs > RENEWAL

        def clock = CLOCK.call(Process::CLOCK_MONOTONIC)

        def enter(database)
          return if @databases.key?(database)

          @lock.synchronize do
            next if @databases.key?(database)

            time = sign
            listed = @link.ask_in(database, 'ZADD', LIST, time.to_s, @prefix)
            remove_abandoned(database, time - ABANDONED)
            @databases = @databases.merge(database => !listed.nil?).freeze
          end
        end

        # Gives the connection the prefix for a name, and returns the server's time.
        def sign
          @link.ask('CLIENT', 'SETNAME', @prefix)
          Integer(@link.call('TIME').first)
        end

        # The keys of workers that were killed. An old entry does not prove it: whoever is still
        # connected may have been stopped in a debugger since yesterday, and the server's clock may
        # have been put right in the meantime.
        def remove_abandoned(database, time)
          old = Array(@link.ask_in(database, 'ZRANGEBYSCORE', LIST, '-inf', time.to_s)).grep(PREFIX)
          return if old.empty?

          connected = @link.call('CLIENT', 'LIST').scan(/ name=(\S+)/).flatten
          (old - connected).each { |prefix| remove(prefix) }
        rescue *Redis.command_errors => e
          Redis.mention_left('a run that was killed', e)
        end

        # Deletes the keys with this prefix, and strikes it out. In all databases, for scripts and the
        # like get to some that no connection has been on. Returns by database how many entries there
        # were. Page by page, for while a script runs the server answers nobody else.
        def remove(prefix)
          databases.to_h do |database|
            cursor = nil
            until cursor == '0'
              cursor, keys = @link.call_in(database, 'SCAN', cursor || '0', 'MATCH', "#{prefix}*", 'COUNT', PAGE.to_s)
              @link.call_in(database, 'DEL', *keys) if keys.any?
            end
            [database, @link.call_in(database, 'ZREM', LIST, prefix)]
          end
        end

        # Those with something in them, or all there are for a user who may not ask.
        def databases
          keyspace = @link.ask('INFO', 'keyspace')
          return keyspace.scan(/^db(\d+):/).map { |(number)| number.to_i } if keyspace

          (0..).take_while { |number| @link.ask('SELECT', number.to_s) }
        end

        def rename_keys(name, command)
          @key_positions.of(command).each { |index| command[index] = "#{@prefix}#{command[index]}" }
          case name
          when 'SORT', 'SORT_RO' then rename_patterns(command)
          when 'MOVE' then enter_named(command[2])
          when 'COPY' then enter_named(command.drop(3).drop_while { |option| !option.casecmp?('DB') }[1])
          end
        end

        # BY and GET are followed by a pattern of keys, unless that has no asterisk.
        def rename_patterns(command)
          (2...(command.size - 1)).each do |index|
            next unless PATTERNS.include?(command[index].upcase) && command[index + 1].include?('*')

            command[index + 1] = "#{@prefix}#{command[index + 1]}"
          end
        end

        # A script that a FLUSHALL is in does not know the databases, and has to look through all.
        def flushing(command)
          command.size == 1 ? Scripts.emptying(@prefix, @databases.keys) : @scripts.running(command)
        end

        def swap(command)
          command[1, 2].each { |database| enter_named(database) }
          command.replace(Scripts.swapping(@prefix, *command[1, 2])) if command.size == 3
        end

        # A database a command names, if it is one. The server tells the app what is wrong with others.
        def enter_named(argument)
          database = Integer(argument.to_s, 10, exception: false)
          enter(database) if database
        end

        def unprefix(key) = key.delete_prefix(@prefix)
      end
    end
  end
end
