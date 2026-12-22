# frozen_string_literal: true

module WebMock
  # Which stubs, request history and configuration a thread sees.
  #
  # Upstream keeps one set per process, and threads a test starts rely on that. Under a thread
  # pool several tests run at once, so each worker gets its own set. Ruby has no "parent thread",
  # but a new thread joins its creator's ThreadGroup, which is what identifies the worker here.
  module Scope
    @isolated = {}.compare_by_identity
    @lock = Mutex.new

    class << self
      # Gives the calling thread, and every thread it starts from now on, its own state, starting
      # from a copy of what was set up before.
      def isolate!
        parents = Scoped.classes.to_h { |klass| [klass, klass.instance] }
        group = Thread.current.group
        group = ThreadGroup.new.add(Thread.current) if group == ThreadGroup::Default
        @lock.synchronize do
          @isolated = @isolated.dup.compare_by_identity
          @isolated[group] = parents.transform_values(&:scoped_copy)
        end
      end

      # The worker is done: its state goes, and its threads see the process-wide set again.
      def release!
        group = Thread.current.group
        @lock.synchronize { @isolated = @isolated.reject { |key, _| key.equal?(group) }.compare_by_identity }
      end

      def fetch(klass)
        return if @isolated.empty?

        @isolated[Thread.current.group]&.fetch(klass)
      end
    end

    # `instance` as upstream's singletons have it, resolved per scope.
    module Scoped
      @classes = []

      class << self
        attr_reader :classes

        def extended(klass)
          super
          @classes << klass
          klass.private_class_method :new
          klass.instance_variable_set(:@process_wide, nil)
        end
      end

      def instance = Scope.fetch(self) || (@process_wide ||= new)
    end
  end
end
