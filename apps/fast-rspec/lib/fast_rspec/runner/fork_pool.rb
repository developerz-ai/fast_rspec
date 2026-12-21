# frozen_string_literal: true

require 'English'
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
        Hooks.run(:before_fork)
        # Compacts and promotes the loaded app so workers keep sharing its pages (Ruby 3.3+).
        Process.warmup if Process.respond_to?(:warmup)
        inherited = []
        Supervisor.new(size, driver, scheduler) { |id| start(id, driver, inherited) }.run
      end

      private

      # `inherited` holds the parent ends open at fork time: a child that kept a sibling's
      # socket would hide that sibling's death from the parent.
      def start(id, driver, inherited)
        parent, child = UNIXSocket.pair
        inherited << parent
        [$stdout, $stderr].each(&:flush)
        pid = Process.fork { child_main(id, driver, child, inherited) }
        child.close
        [pid, Wire.new(parent)]
      end

      def child_main(id, driver, socket, inherited)
        trap('INT', 'IGNORE') # Ctrl-C reaches the whole group; the parent decides
        inherited.each { |io| io.close unless io.closed? }
        Worker.new(id, driver, Wire.new(socket)).run
        [$stdout, $stderr].each(&:flush)
      ensure
        # The parent's at_exit handlers (its reporter among them) are not ours to run.
        exit!($ERROR_INFO ? 1 : 0)
      end
    end
  end
end
