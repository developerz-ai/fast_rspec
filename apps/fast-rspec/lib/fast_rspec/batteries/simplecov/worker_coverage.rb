# frozen_string_literal: true

# With FAST_RSPEC_COVERAGE=1 it is base.rb itself that gets here.
require 'fast_rspec/base' unless defined?(FastRspec::Runner)

module FastRspec
  module Batteries
    module SimpleCov
      # One result for a whole fork pool. Coverage starts once, in the parent, before the app
      # loads. Right before the first fork the parent takes its counters and zeroes them, so
      # whatever a worker finds counted at its end is its own work: it leaves just that in a
      # file, and the parent adds the files to its own counters. Load-time hits are counted once,
      # as in a serial run. The thread pool is one process and needs none of this.
      module WorkerCoverage
        class << self
          def install
            hooks = Runner::Hooks
            hooks.on(:before_fork, :simplecov) { prepare }
            hooks.on(:worker_boot, :simplecov) { |id| enter(id) }
            hooks.on(:worker_exit, :simplecov) { leave }
          end

          # True in the process whose forks are pool workers rather than the user's own.
          def pool_parent? = @parent_pid == Process.pid

          # Called by every fork of the parent. Not done in the before_fork hook, because hooks
          # that follow ours may still run code of the project.
          def take_parent_counters
            return if @taken

            @taken = true
            own = Measurement.project_files(Coverage.result(stop: false, clear: true))
            @parent_counters << own
            @known = own
          end

          # Adds what the parent counted before forking and what its workers did.
          def merge_into(coverage)
            return coverage unless pool_parent?

            @parent_counters.each { |counters| CounterMerge.add(coverage, counters) }
            Dir[File.join(@dir, '*')].grep_v(/\.partial\z/).each { |path| CounterMerge.add(coverage, read(path)) }
            coverage
          ensure
            discard
          end

          def discard
            return unless pool_parent?

            FileUtils.rm_rf(@dir)
            @parent_pid = @dir = @known = @parent_counters = nil
          end

          private

          def prepare
            return unless Coverage.running?

            @taken = false
            return if pool_parent?

            require 'tmpdir'
            ForkTracking.install
            @dir = Dir.mktmpdir('fast_rspec-coverage-')
            @parent_counters = []
            @parent_pid = Process.pid
          end

          def enter(id)
            return if @parent_pid.nil? || pool_parent? || !Coverage.running?

            # Not among the first workers: the parent may have run code since it was zeroed, and a
            # fork starts with its counts of methods.
            Coverage.result(stop: false, clear: true) unless Dir.empty?(@dir)
            @file = File.join(@dir, "#{id}-#{Process.pid}")
            File.write(@file, '')
          end

          def leave
            return unless @file
            # The suite called SimpleCov.result in the worker, so upstream's own store has it.
            return File.delete(@file) unless Coverage.running?

            partial = "#{@file}.partial"
            counted = CounterMerge.counted(Measurement.project_files(Coverage.peek_result), @known)
            File.binwrite(partial, Marshal.dump(counted))
            File.rename(partial, @file)
          end

          def read(path)
            data = File.binread(path)
            return Marshal.load(data) unless data.empty? # rubocop:disable Security/MarshalLoad -- written by our own worker

            warn 'SimpleCov: a test worker died before reporting; the code only it ran shows as missed'
            {}
          end
        end
      end
    end
  end
end
