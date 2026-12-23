# frozen_string_literal: true

module FastRspec
  module Runner
    # What tests change for a while and then put back. Threads that do so at the same time put back
    # each other's value, and it stays. A unit that runs alone afterwards has to find what a worker
    # process forked for it would.
    class Surroundings
      def initialize
        @environment = ENV.to_h
        @directory = Dir.pwd
        @verbose = $VERBOSE
        @streams = [$stdout, $stderr]
      end

      # Variables that have been added stay: a library may have set them while it loaded, and in this
      # process it does not load again.
      def restore
        @environment.each { |name, value| ENV[name] = value unless ENV[name] == value }
        $VERBOSE = @verbose
        $stdout, $stderr = @streams
        Dir.chdir(@directory) unless directory_now == @directory
      rescue SystemCallError
        nil # it is gone; the unit will tell if it needs one
      end

      private

      def directory_now
        Dir.pwd
      rescue SystemCallError
        nil # a test has removed the one that it was in
      end
    end
  end
end
