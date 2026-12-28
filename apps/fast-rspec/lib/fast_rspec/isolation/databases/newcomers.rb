# frozen_string_literal: true

require 'tempfile'

module FastRspec
  module Isolation
    module Databases
      # A model that connects by hand and is loaded by an example leads to a database that nobody knew of
      # when the clones were made. Workers that connect to it share it, which has to be said. One that a single worker
      # has connected to may be a test's own: nothing tells when it was made if no worker has a clone on that server.
      module Newcomers
        # Of the servers themselves.
        SYSTEM = ['', 'postgres', 'template1', 'mysql', 'information_schema', 'performance_schema', 'sys'].freeze

        class << self
          # In the parent, with the keys of all databases that are known there, isolated or not.
          def prepare(keys, clones)
            @keys = keys
            @clones = clones
            @began = now
            # Whichever worker takes the byte is the one to say it.
            @turn, turn = IO.pipe
            turn.write('.')
            @seen = Tempfile.create('fast_rspec', mode: File::APPEND)
            File.delete(@seen) # it stays for those who have it open: the workers
          rescue SystemCallError => e
            Isolation.debug("nothing tells which databases workers share: #{e.message}")
          end

          # For the worker, with the names of its clones.
          def install(names) = @names = [*@names, *names]

          # Also of one that has been made since, which is the test's own.
          def known?(engine, parameters)
            name = parameters[KeptConnections.option(engine)].to_s
            return true if SYSTEM.include?(name) || @names.include?(name)
            return true if engine == SQLite && (SQLite.memory?(name) || !older?(SQLite.path(name)))
            return true if engine != SQLite && @clones.made_since?(engine, parameters, name)

            @keys.any? { |key| KeptConnections.leads_to?(key, engine, parameters) }
          end

          def report(engine, parameters)
            name = parameters[KeptConnections.option(engine)]
            return unless second?([engine.name, *parameters.values_at(:host, :port, :socket), name].inspect)
            return unless @turn.read_nonblock(1, exception: false) == '.'

            Runner.say("workers share #{name}, which a model has connected to since the tests began. Name it in the " \
                       'test environment in database.yml, and every worker gets a copy; with `database_tasks: ' \
                       'false` they share it and nothing is said.', STDERR) # rubocop:disable Style/GlobalStdStream
          rescue IOError, SystemCallError
            nil # a test has closed our pipe or our file
          end

          private

          # Whether another worker has connected there before this one.
          def second?(database)
            return false unless @seen

            line = "#{Runner.worker_id} #{database}".b
            @seen.syswrite("#{line}\n") unless seen.include?(line)
            seen.any? { |other| other != line && other.end_with?(" #{database}".b) }
          end

          def seen = @seen.pread(@seen.size, 0).lines(chomp: true)

          # Not by a method that tests stub.
          def older?(file)
            File::Stat.new(file).mtime.to_f < @began
          rescue SystemCallError
            false
          end

          # Tests change what Time.now says.
          def now = Process.clock_gettime(Process::CLOCK_REALTIME)
        end
      end
    end
  end
end
