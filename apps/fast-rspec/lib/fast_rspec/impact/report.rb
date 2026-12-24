# frozen_string_literal: true

module FastRspec
  module Impact
    # What the only unit of a worker process needed. Filled in as it is sent to the parent, since the hooks that
    # clean up after the tests are the last to run.
    class Report
      # The id of the unit; nil if the worker had none to run.
      attr_accessor :unit

      # The names of the files.
      attr_reader :files

      def initialize(trace)
        @trace = trace
        @seconds = seconds_of_children
      end

      # Whether other programs were started, which may have run any of the project's code.
      def programs? = @programs

      def marshal_dump = [@unit, @trace.own, seconds_of_children > @seconds || children?]

      def marshal_load((unit, files, programs))
        @unit = unit
        @files = files
        @programs = programs
      end

      private

      # Of those that have ended.
      def seconds_of_children = Process.times.then { |times| times.cutime + times.cstime }

      # Asked in a way that takes no exit status from whoever waits for it.
      def children?
        lists = Dir.glob('/proc/self/task/*/children')
        return lists.any? { |list| File.read(list).match?(/\d/) } if lists.any?

        parents = IO.popen(%w[ps -A -o ppid=], &:readlines)
        parents.count { |line| line.to_i == Process.pid } > 1 # this one is the other
      rescue SystemCallError
        true
      end
    end
  end
end
