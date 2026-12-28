# frozen_string_literal: true

module FastRspec
  module Impact
    # Learns which of the project's files this process loads or reads, and in which of them a method or a block
    # runs. Not with Ruby's Coverage: that can be started only once and is SimpleCov's or the project's, slows down
    # all code, of gems as well, and has Bootsnap compile everything anew. A trace point for each file costs
    # nothing any more once it has been hit.
    class Trace
      def initialize(snapshot)
        @snapshot = snapshot
        @names = {}
        @points = []
        @home = {}
      end

      # Whatever Ruby compiles, or takes from a cache of compiled code: files, templates, strings with a path. What a
      # Gemfile or gemspec has loaded, as the version of the project, is there already.
      def start
        $LOADED_FEATURES.filter_map { |path| @snapshot.known(path) }.each { |name| @home[name] = { nil => true } }
        @compiled = TracePoint.new(:script_compiled) { |event| watch(event.instruction_sequence) }
        @compiled.enable
        Reads.follow(self)
      end

      # From here on this process and its forks are about to run tests.
      def settle
        @own ||= {}
        self
      end

      # By the names of the files that were loaded before that: the lines at which the methods and blocks begin
      # that ran by then. Among them is nil if the file was also read.
      attr_reader :home

      # The names of the files that were loaded or read since, or of which a method or block ran.
      def own = @own.keys

      # By code at that place. When it is ours, it only looks whether the project mentions a gem.
      def read(path, place)
        path = path.to_path if path.respond_to?(:to_path)
        name = @snapshot.known(path) if path.is_a?(String)
        return if name.nil? || place.path.to_s.start_with?(LIB)

        @own ? @own[name] = true : (@home[name] ||= {})[nil] = true
      rescue ArgumentError, EncodingError
        nil # no valid path, as the method that was called is about to say
      end

      private

      # Whatever goes wrong in here would do so in the middle of the project's code.
      def watch(code)
        path = code.absolute_path || code.path
        name = @names.fetch(path) { @names[path] = @snapshot.name_of(path) }
        return unless name
        return @own[name] = true if @own

        @home[name] ||= {}
        point = TracePoint.new(:call, :b_call) { |event| ran(name, event.lineno, point) }
        point.enable(target: code)
        @points << point
      rescue ArgumentError
        nil # there is no method or block in it
      end

      def ran(name, line, point)
        return @home[name][line] = true unless @own

        @own[name] = true
        point.disable
      end
    end
  end
end
