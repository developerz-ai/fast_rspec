# frozen_string_literal: true

module FastRspec
  # Gives every worker its own slot of whatever workers would otherwise collide on. Pools and
  # frontends know nothing of it: everything happens in the runner's lifecycle hooks.
  #
  # Each resource has an off switch, `FastRspec.configuration.disable(:databases)`:
  # connections, databases, redis, storage, cache, generators, executors; `:isolation` turns them all off.
  module Isolation
    class Error < FastRspec::Error; end

    autoload :Belongings,       'fast_rspec/isolation/belongings'
    autoload :Cache,            'fast_rspec/isolation/cache'
    autoload :Connections,      'fast_rspec/isolation/connections'
    autoload :Databases,        'fast_rspec/isolation/databases'
    autoload :Executors,        'fast_rspec/isolation/executors'
    autoload :Generators,       'fast_rspec/isolation/generators'
    autoload :ParallelizeSetup, 'fast_rspec/isolation/parallelize_setup'
    autoload :Redis,            'fast_rspec/isolation/redis'
    autoload :Storage,          'fast_rspec/isolation/storage'

    TMP_ROOT = 'tmp/fast_rspec'
    # Asked before there are tests, which may stub ENV.
    DEBUG = ENV['FAST_RSPEC_DEBUG'] == '1'
    # Workers that are threads end at the same time. If one were not counted, nothing would be prepared for those
    # that come after them.
    COUNTING = Mutex.new
    private_constant :COUNTING, :DEBUG

    class << self
      # Safe to call before the app is loaded: what there is to isolate is detected when the
      # run starts, not here.
      def install!
        return if @home_pid == Process.pid

        @home_pid = Process.pid
        Runner::Hooks.on(:before_fork, :isolation) { prepare }
        Runner::Hooks.on(:each_fork, :isolation) { before_fork }
        Runner::Hooks.on(:worker_boot, :isolation) { |id| boot(id) }
        Runner::Hooks.on(:unit_end, :isolation) { end_unit }
        Runner::Hooks.on(:worker_park, :isolation) { |id| park(id) }
        Runner::Hooks.on(:worker_exit, :isolation) { |id| release(id) }
        Runner::Hooks.on(:worker_lost, :isolation) { |id| lose(id) }
        Runner::Hooks.on(:worker_slot_release, :isolation) { |id| release_slot(id) }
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

      # Tells workers and runs apart. Process ids repeat themselves in containers, and SecureRandom is
      # what tests stub, or a helper for all of them.
      def token = Random.urandom(6).unpack1('H*')

      # For what a forked worker does last of all: exit handlers run in the reverse order, and those
      # of its tests come after this. A process that a test forks inherits it.
      def after_exit_handlers
        pid = Process.pid
        at_exit { yield if Process.pid == pid }
      end

      def debug(message)
        warn("fast_rspec isolation: #{message}") if DEBUG
      end

      private

      def prepare
        @workers = 0
        @resources = [Connections, Databases, Redis, Storage, Cache, Generators, Executors].select(&:applies?)
        @resources.each(&:prepare)
      end

      def before_fork
        Databases.disconnect
        Connections.mention_foreign
      end

      def boot(id)
        COUNTING.synchronize do
          # The thread pool runs no before_fork hook; its first worker, whichever that is, prepares.
          prepare if threads? && @workers.to_i.zero?
          @workers += 1
        end
        @resources.each { |resource| resource.boot(id) }
      end

      def end_unit
        Generators.release
        Redis.renew if @resources.include?(Redis)
      end

      def park(id)
        Databases.park(id) if @resources.include?(Databases)
      end

      def release(id)
        @resources.each { |resource| resource.release(id) }
      ensure
        COUNTING.synchronize { @workers -= 1 }
      end

      # In the parent, for a worker that died. It may have cleaned up part of this itself.
      def lose(id)
        @resources.each do |resource|
          next if resource == Databases && Runner::Hooks.deferred_shutdown?

          resource.lost(id) if resource.respond_to?(:lost)
        rescue StandardError => e
          debug("#{resource.name} of worker #{id} is not cleaned up: #{e.message}")
        end
      end

      def release_slot(id)
        Databases.lost(id) if @resources.include?(Databases)
      rescue StandardError => e
        debug("#{Databases.name} of worker #{id} is not cleaned up: #{e.message}")
      end
    end
  end
end
