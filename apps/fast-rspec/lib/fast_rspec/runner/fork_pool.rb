# frozen_string_literal: true

require 'socket'

module FastRspec
  module Runner
    # CRuby's pool: everything is loaded once in the parent and shared copy-on-write.
    class ForkPool
      attr_reader :size

      def initialize(size)
        @size = size
      end

      def run(driver, scheduler)
        Hooks.run(:before_fork, size)
        # Compacts and promotes the loaded app so workers keep sharing its pages (Ruby 3.3+).
        Process.warmup if Process.respond_to?(:warmup)
        @parents = []
        Supervisor.new(size, driver, scheduler) { |id| start(id, driver) }.run
      end

      private

      # A child that kept a sibling's socket would hide that sibling's death from the parent, so
      # each child closes the parent ends that are open when it is forked.
      def start(id, driver)
        parent, child = UNIXSocket.pair
        @parents.reject!(&:closed?)
        @parents << parent
        Hooks.run(:each_fork)
        [$stdout, $stderr].each(&:flush)
        pid = Process.fork { child_main(id, driver, child) }
        child.close
        [pid, Wire.new(parent)]
      end

      def child_main(id, driver, socket)
        trap('INT', 'IGNORE') # Ctrl-C reaches the whole group; the parent decides
        # Several workers cannot share a prompt and would wait forever. A file or pipe stays.
        $stdin.reopen(File::NULL) if $stdin.tty?
        @parents.each(&:close)
        leave_parents_handlers_alone
        streams = [$stdout, $stderr].map(&:dup)
        Worker.new(id, driver, Wire.new(socket)).run
        # A driver may have captured the output, which nobody collects after the last unit: what
        # exit handlers print goes where it would have without one.
        [$stdout, $stderr].zip(streams) { |stream, original| stream.reopen(original) }
      end

      # Handlers run last in, first out: those that tests register come before this one, which
      # ends the process before the parent's (its reporter among them) get their turn.
      def leave_parents_handlers_alone
        inherited = temporary_files
        worker = Process.pid
        at_exit do
          next if Process.pid != worker # a process some test has forked

          error = $! # rubocop:disable Style/SpecialGlobalVars -- the English name needs a require
          warn error.full_message unless error.nil? || error.is_a?(SystemExit)
          (temporary_files - inherited).each(&:close!) # `exit!` skips finalizers
          [$stdout, $stderr].each(&:flush)
          exit!(error.nil? || (error.is_a?(SystemExit) && error.success?))
        end
      end

      def temporary_files
        Object.autoload?(:Tempfile) || !defined?(::Tempfile) ? [] : ObjectSpace.each_object(::Tempfile).to_a
      end
    end
  end
end
