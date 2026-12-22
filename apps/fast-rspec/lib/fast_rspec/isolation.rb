# frozen_string_literal: true

module FastRspec
  # Gives every worker its own slot of whatever workers would otherwise collide on. Pools and
  # frontends know nothing of it: everything happens in the runner's lifecycle hooks.
  #
  # Each resource has an off switch, `FastRspec.configuration.disable(:databases)`:
  # databases, redis, storage, cache, generators; `:isolation` turns them all off.
  module Isolation
    class Error < FastRspec::Error; end

    autoload :Cache,            'fast_rspec/isolation/cache'
    autoload :Databases,        'fast_rspec/isolation/databases'
    autoload :Generators,       'fast_rspec/isolation/generators'
    autoload :ParallelizeSetup, 'fast_rspec/isolation/parallelize_setup'
    autoload :Redis,            'fast_rspec/isolation/redis'
    autoload :Storage,          'fast_rspec/isolation/storage'

    TMP_ROOT = 'tmp/fast_rspec'

    class << self
      # Safe to call before the app is loaded: what there is to isolate is detected when the
      # run starts, not here.
      def install!
        return if @home_pid == Process.pid

        @home_pid = Process.pid
        Runner::Hooks.on(:before_fork, :isolation) { prepare }
        Runner::Hooks.on(:each_fork, :isolation) { Databases.disconnect }
        Runner::Hooks.on(:worker_boot, :isolation) { |id| boot(id) }
        Runner::Hooks.on(:unit_end, :isolation) { Generators.release }
        Runner::Hooks.on(:worker_exit, :isolation) { |id| release(id) }
      end

      # True when workers are threads of the process that loaded the suite, false in a fork.
      def threads? = Process.pid == @home_pid

      def enabled?(name)
        config = FastRspec.configuration
        !config.disabled?(:isolation) && !config.disabled?(name)
      end

      # A port of the worker's own: `base` for the first worker and for serial runs.
      def port(base, worker = Runner.worker_id) = base + worker.to_i

      # A directory of the worker's own, created on first use.
      def tmp_dir(*segments, worker: Runner.worker_id)
        path = File.join(Dir.pwd, TMP_ROOT, "w#{worker.to_i}", *segments)
        require 'fileutils'
        FileUtils.mkdir_p(path)
        path
      end

      # Makes a name (index, bucket prefix, queue) the worker's own; unchanged in serial runs.
      def name(base, worker = Runner.worker_id) = worker ? "#{base}_#{worker}" : base

      def debug(message)
        warn("fast_rspec isolation: #{message}") if ENV['FAST_RSPEC_DEBUG'] == '1'
      end

      private

      def prepare
        @workers = 0
        @resources = [Databases, Redis, Storage, Cache, Generators].select(&:applies?).each(&:prepare)
      end

      def boot(id)
        # The thread pool runs no before_fork hook; its first worker, whichever that is, prepares.
        prepare if threads? && @workers.to_i.zero?
        @workers += 1
        @resources.each { |resource| resource.boot(id) }
      end

      def release(id)
        @resources.each { |resource| resource.release(id) }
        @workers -= 1
      end
    end
  end
end
