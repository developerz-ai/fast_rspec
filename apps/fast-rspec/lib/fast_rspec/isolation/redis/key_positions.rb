# frozen_string_literal: true

module FastRspec
  module Isolation
    module Redis
      # Which arguments of a command are keys. The server knows, for every command it has. Another
      # server may have others, so there is one of these for each.
      class KeyPositions
        # Answered without asking. Some are sent while a connection is being set up, some to servers
        # that have no keys, and with a connection that has subscribed nothing else can be asked.
        WITHOUT_KEYS = %w[
          AUTH HELLO SELECT CLIENT ROLE READONLY READWRITE ASKING PING ECHO QUIT RESET SENTINEL CLUSTER
          INFO CONFIG COMMAND TIME WAIT WAITAOF LASTSAVE SAVE BGSAVE BGREWRITEAOF SHUTDOWN MONITOR SLOWLOG LATENCY
          MULTI EXEC DISCARD UNWATCH FUNCTION ACL MODULE PUBSUB PUBLISH SPUBLISH
          SUBSCRIBE PSUBSCRIBE SSUBSCRIBE UNSUBSCRIBE PUNSUBSCRIBE SUNSUBSCRIBE
        ].to_h { |name| [name, true] }.freeze
        # The number of keys is an argument, the keys follow it. Scripts are renamed from within.
        COUNTED = %w[FCALL FCALL_RO].each(&:freeze).freeze
        # They belong to the server, and find keys by the beginning of their names. Suggestions are keys.
        INDEXES = /\A(?:FT\.(?!SUG)|TS\.(?:MGET|MRANGE|MREVRANGE|QUERYINDEX)\z)/

        Spec = Struct.new(:from, :to, :every, :movable) do
          def positions(size)
            return [] if from.zero?

            # No further than there are arguments: the server says which are missing.
            from.step(to.negative? ? size + to : [to, size - 1].min, every).to_a
          end
        end

        PROBE = 'fast_rspec:probe'

        def initialize(link)
          @link = link
          @specs = {}.freeze
          @lock = Mutex.new
        end

        def of(command)
          name = command.first.upcase
          return (3...[3 + command[2].to_i, command.size].min).to_a if COUNTED.include?(name)

          spec = spec_for(name, command)
          return [] unless spec

          spec.movable ? ask_server(command) : spec.positions(command.size)
        end

        private

        def spec_for(name, command)
          learn(name) unless @specs.key?(name)
          # Container commands (OBJECT ENCODING, XGROUP CREATE) keep a spec per subcommand.
          @specs["#{name}|#{command[1].to_s.upcase}"] || @specs[name]
        end

        # All commands at once would take as long as a hundred of them. What the server does not know
        # is asked again: it may be about to load a module.
        def learn(name)
          specs = {}
          Array(@link.call('COMMAND', 'INFO', name)).compact.each { |entry| add_spec(specs, entry) }
          mention_indexes(name) if specs.key?(name) && INDEXES.match?(name)
          @lock.synchronize { @specs = @specs.merge(specs).freeze }
        end

        def mention_indexes(name)
          Redis.mention(:indexes, <<~TEXT.tr("\n", ' ').strip)
            #{name}: all workers share the indexes of Redis' search and time series, and the keys in them have a
            prefix, so an index over `user:*` finds nothing. Tests that need them pass with FAST_RSPEC_WORKERS=1,
            or with FAST_RSPEC_DISABLE=redis if the names of indexes and keys contain TEST_ENV_NUMBER.
          TEXT
        end

        def add_spec(specs, entry)
          name, _arity, flags, first, last, step = entry
          specs[name.upcase] = Spec.new(first, last, step, flags.map(&:to_s).include?('movablekeys'))
          Array(entry[9]).each { |subcommand| add_spec(specs, subcommand) }
        end

        # Where keys are depends on the other arguments (ZUNIONSTORE, XREAD, SORT ... STORE).
        # The server names them but not their positions: an argument that equals a key yet is
        # something else (ZUNIONSTORE out 2 2 other) is told apart by asking about a stand-in.
        # Unknown positions would leave keys unprefixed, so any other failure is raised.
        def ask_server(command)
          keys = keys_of(command).tally
          candidates = (1...command.size).select { |position| keys.key?(command[position]) }
          seen = candidates.map { |at| command[at] }.tally
          candidates.select { |at| seen[command[at]] <= keys[command[at]] || key_at?(command, at) }
        end

        def keys_of(command)
          @link.call('COMMAND', 'GETKEYS', *command)
        rescue *Redis.command_errors => e
          # With arguments it cannot make sense of, the command itself fails, and says why.
          return [] if e.message.match?(/no key arguments|Invalid/)

          raise Isolation::Error, "cannot tell which arguments of #{command.first} are keys: #{e.message}"
        end

        # A stand-in where a number belongs makes the command invalid: that argument is no key.
        def key_at?(command, position)
          @link.call('COMMAND', 'GETKEYS', *command.dup.tap { |probe| probe[position] = PROBE }).include?(PROBE)
        rescue *Redis.command_errors
          false
        end
      end
    end
  end
end
