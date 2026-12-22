# frozen_string_literal: true

module FastRspec
  module Isolation
    module Redis
      # Which arguments of a command are keys. The server knows, for every command it has.
      module KeyPositions
        # Answered without asking, some because they are sent while a connection is being set up.
        WITHOUT_KEYS = %w[
          AUTH HELLO SELECT CLIENT ROLE READONLY READWRITE ASKING PING ECHO QUIT RESET
          INFO CONFIG COMMAND TIME WAIT LASTSAVE
          MULTI EXEC DISCARD UNWATCH SCRIPT FUNCTION ACL PUBLISH SPUBLISH PUBSUB SWAPDB
        ].freeze
        # The number of keys is an argument, the keys follow it.
        COUNTED = %w[EVAL EVALSHA EVAL_RO EVALSHA_RO FCALL FCALL_RO].freeze

        Spec = Struct.new(:from, :to, :every, :movable) do
          def positions(size)
            return [] if from.zero?

            from.step(to.negative? ? size + to : to, every).to_a
          end
        end

        PROBE = 'fast_rspec:probe'

        @specs = {}.freeze
        @lock = Mutex.new

        class << self
          def of(command, client)
            name = command.first.upcase
            return (3...(3 + command[2].to_i)).to_a if COUNTED.include?(name)

            spec = spec_for(name, command, client)
            return [] unless spec

            spec.movable ? ask_server(command, client) : spec.positions(command.size)
          end

          private

          def spec_for(name, command, client)
            load_specs(client) if @specs.empty?
            # Container commands (OBJECT ENCODING, XGROUP CREATE) keep a spec per subcommand.
            @specs["#{name}|#{command[1].to_s.upcase}"] || @specs[name]
          end

          def load_specs(client)
            specs = {}
            client.call_v(%w[COMMAND]).each { |entry| add_spec(specs, entry) }
            @lock.synchronize { @specs = specs.freeze }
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
          def ask_server(command, client)
            keys = keys_of(command, client)
            candidates = (1...command.size).select { |position| keys.include?(command[position]) }
            ambiguous = keys.tally.select { |key, count| candidates.count { |at| command[at] == key } > count }.keys
            candidates.select { |at| !ambiguous.include?(command[at]) || key_at?(command, at, client) }
          end

          def keys_of(command, client)
            client.call_v(['COMMAND', 'GETKEYS', *command])
          rescue ::RedisClient::CommandError, *redis_gem_errors => e
            return [] if e.message.include?('no key arguments')

            raise Isolation::Error, "cannot tell which arguments of #{command.first} are keys: #{e.message}"
          end

          # A stand-in where a number belongs makes the command invalid: that argument is no key.
          def key_at?(command, position, client)
            client.call_v(['COMMAND', 'GETKEYS', *command.dup.tap { |probe| probe[position] = PROBE }]).include?(PROBE)
          rescue ::RedisClient::CommandError, *redis_gem_errors
            false
          end

          # The redis gem re-raises redis-client's errors as its own.
          def redis_gem_errors = defined?(::Redis::CommandError) ? [::Redis::CommandError] : []
        end
      end
    end
  end
end
