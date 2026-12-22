# frozen_string_literal: true

require 'fast_rspec/worker_group'
require 'monitor'

module VCR
  # Loading VCR is something the test process's main thread does; its cassettes are visible to
  # every thread that has not inserted its own.
  MainThread = Thread.current

  # Which cassettes and switches a thread sees: its own, on top of those of its root thread. The
  # root is the main thread, or, when a pool runs tests on several threads at once, the worker
  # thread that started this one.
  class Contexts
    Context = Struct.new(:turned_off, :ignore_cassettes, :cassettes, :linked) do
      def turned_on? = !(linked || self).turned_off
    end

    def initialize
      @lock = Monitor.new
      @roots = {}.compare_by_identity
      @contexts = {}.compare_by_identity
      @contexts[MainThread] = Context.new(false, false, [], nil)
    end

    def current = @contexts[Fiber.current] || of(Thread.current)

    def of(thread)
      @contexts[thread] || @lock.synchronize do
        forget_finished_threads
        @contexts[thread] ||= child_of(@contexts[root_of(thread)])
      end
    end

    # The calling thread, and every thread it starts from now on, stops seeing other tests'.
    def isolate!
      @lock.synchronize do
        thread = Thread.current
        group = FastRspec::WorkerGroup.current
        group = FastRspec::WorkerGroup.enter if group == ThreadGroup::Default
        root = @contexts[MainThread]
        @roots[group] = thread
        @contexts[thread] = Context.new(root.turned_off, root.ignore_cassettes, [], nil)
      end
    end

    def link(thread, key)
      context = of(thread)
      @lock.synchronize { @contexts[key] = context }
    end

    def unlink(key) = @lock.synchronize { @contexts.delete(key) }

    private

    def root_of(thread)
      group = thread == Thread.current ? FastRspec::WorkerGroup.current : thread.group
      @roots[group] || MainThread
    end

    def child_of(context) = Context.new(context.turned_off, context.ignore_cassettes, [], context)

    # A finished root stays while threads it started still run: they read its cassettes.
    def forget_finished_threads
      @roots.delete_if { |group, _| group.list.empty? }
      roots = @roots.values
      @contexts.delete_if do |key, _|
        key.is_a?(Thread) && key != MainThread && !key.alive? && !roots.include?(key)
      end
    end
  end
end
