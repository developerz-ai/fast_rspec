# frozen_string_literal: true

module FastRspec
  module Runner
    # `timeout` sends its SIGTERM twice, to the command and then to the whole group, microseconds apart. So every worker
    # gets one, and the parent two. A terminal that is closed does much the same with SIGHUP. The first signal has the
    # workers clean up, and no other is to cut that short.
    module Termination
      class << self
        # For the parent, whose hands are tied for Supervisor::LAST_SECONDS at most, while Ctrl-C still gets through.
        # Has to be the first thing of all in an `ensure`: Ruby looks for signals whenever a method returns or a branch
        # is taken. One that comes while no other exception is on its way was the first after all, and counts.
        def held_back
          missed = nil
          term = trap('TERM') { missed = 'TERM' }
          hup = trap('HUP') { missed = 'HUP' }
          yield
        ensure
          give_back('TERM', term)
          give_back('HUP', hup)
          Process.kill(missed, Process.pid) if missed && $!.nil? # rubocop:disable Style/SpecialGlobalVars -- as in ForkPool
        end

        # For the parent, when it kills its workers one after the other: whoever presses Ctrl-C once more must not save
        # the rest of them. That, too, has to be the first thing of all.
        def at_once
          int = trap('INT') { nil }
          yield
        ensure
          give_back('INT', int)
        end

        # For a worker: from here on they are ignored if the block says so. If not, it was meant for this process alone.
        # The first thing of all where one has just come, as the next may be there already.
        def ignored_if
          term = trap('TERM') { yield || let_through('TERM', term) }
          hup = trap('HUP') { yield || let_through('HUP', hup) }
        end

        private

        def give_back(signal, handler) = trap(signal, handler || 'DEFAULT')

        def let_through(signal, handler)
          give_back(signal, handler)
          Process.kill(signal, Process.pid)
        end
      end
    end
  end
end
