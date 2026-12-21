# frozen_string_literal: true

module FastRspec
  module MinitestPool
    # The one line that repeats, in one process and in order, what the failing worker ran.
    class Reproduction
      VARIABLE = 'FAST_RSPEC_SEQUENCE'
      SEPARATOR = '|'
      PLAIN = %r{\A[\w@%+=:,./-]+\z}

      # The sequence this run was asked to repeat.
      def self.requested = ENV[VARIABLE]&.split(SEPARATOR)&.map { |id| id.gsub('%7C', SEPARATOR) }

      def initialize(sequence, workers:, options:)
        @sequence = sequence
        @workers = workers
        @options = options
      end

      def to_s
        # Slices depend on the number of workers.
        environment = { 'FAST_RSPEC_WORKERS' => @workers.to_s, 'SEED' => @options[:seed].to_s,
                        VARIABLE => @sequence.map { |id| id.gsub(SEPARATOR, '%7C') }.join(SEPARATOR) }
        "Reproduce: #{environment.map { |name, value| "#{name}=#{quote(value)}" }.join(' ')} #{command}"
      end

      private

      def command
        prefix = 'bundle exec ' if ENV['BUNDLE_GEMFILE'] && ENV['RUBYOPT'].to_s.include?('bundler/setup')
        "#{prefix}#{original_command}"
      end

      # Linux remembers the exact command, ruby's own flags and `-e` script included.
      def original_command
        words = File.binread('/proc/self/cmdline').force_encoding(Encoding.default_external).split("\0")
        words.map { |word| quote(word) }.join(' ')
      rescue SystemCallError
        "ruby #{quote($PROGRAM_NAME)} #{@options[:args]}"
      end

      def quote(word) = word.match?(PLAIN) ? word : "'#{word.gsub("'", "'\\\\''")}'"
    end
  end
end
