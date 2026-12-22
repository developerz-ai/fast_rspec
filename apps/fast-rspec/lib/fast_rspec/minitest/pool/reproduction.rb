# frozen_string_literal: true

module FastRspec
  module MinitestPool
    # The one line that repeats, in one process and in order, what a worker ran.
    class Reproduction
      SERIAL = 'Passes with FAST_RSPEC_WORKERS=1, a serial run? Then tests that ran at the same time share a ' \
               'file, a port or other state.'
      PASSED = 'Passed without the other workers: what failed shares a file, a port or other state with tests ' \
               'that ran at the same time. FAST_RSPEC_WORKERS=1 runs the suite serially.'

      VARIABLE = 'FAST_RSPEC_SEQUENCE'
      SEPARATOR = '|'
      PLAIN = %r{\A[\w@%+=:,./-]+\z}

      # The sequence this run was asked to repeat, and nothing that its tests may start.
      def self.requested = ENV.delete(VARIABLE)&.split(SEPARATOR)&.map { |id| id.gsub('%7C', SEPARATOR) }

      def initialize(sequence, workers:, options:)
        @sequence = sequence
        @workers = workers
        @options = options
      end

      def to_s
        # A machine with a single core would not start the pool, which reads the sequence.
        environment = { 'FAST_RSPEC_WORKERS' => @workers.to_s, 'SEED' => @options[:seed].to_s,
                        VARIABLE => @sequence.map { |id| id.gsub(SEPARATOR, '%7C') }.join(SEPARATOR) }
        # The positions in a name are those among the tests that the class has here.
        partition = Runner::Partition.taken
        environment[Runner::Partition::VARIABLE] = partition.name if partition&.divided?
        "Reproduce: #{environment.map { |name, value| "#{name}=#{quote(value)}" }.join(' ')} #{command}"
      end

      private

      def command
        # RUBYOPT would say so, too, unless the suite cleared it for the processes that it starts.
        prefix = 'bundle exec ' if ENV['BUNDLE_GEMFILE'] && defined?(::Bundler)
        "#{prefix}#{original_command}"
      end

      # Linux remembers the exact command, ruby's own flags and `-e` script included.
      def original_command
        given = Upstream::CommandLine.given
        words = [RbConfig.ruby, *given] if given
        words ||= File.binread('/proc/self/cmdline').force_encoding(Encoding.default_external).split("\0")
        words.map { |word| quote(word) }.join(' ')
      rescue SystemCallError
        "ruby #{quote($PROGRAM_NAME)} #{@options[:args]}"
      end

      def quote(word) = word.match?(PLAIN) ? word : "'#{word.gsub("'", "'\\\\''")}'"
    end
  end
end
