# frozen_string_literal: true

require 'etc'

module FastRspec
  module Runner
    # What the machine leaves to this process. A container may be given less than there is:
    # Etc.nprocessors heeds CPU affinity but no quota, and says 64 where only 2 CPUs may be used.
    class Machine
      CGROUPS = 'sys/fs/cgroup'

      # Memory cgroups report, in version 1, a limit near this when there is none.
      UNLIMITED = 1 << 60

      # What a process adds to its score, from 0 to 1000, by which the kernel chooses. Chrome's tabs do the same.
      EXPENDABLE = 300

      # `root` is where /proc and /sys are found.
      def initialize(root = '/')
        @root = root
      end

      # At least 1; part of a CPU counts as one.
      def processors = [Etc.nprocessors, *cpu_quotas.map(&:ceil)].min.clamp(1..)

      # Bytes that can be taken before the kernel kills something, or nil if nothing here says so.
      def free_memory
        in_kilobytes = read('proc/meminfo')&.slice(/^MemAvailable:\s+(\d+)/, 1)
        [(in_kilobytes.to_i * 1024 if in_kilobytes), *memory_left_in_cgroups].compact.min
      end

      # Whether so many more processes and threads, which Linux counts together, are below every limit for certain. All
      # that is known at no cost is how many the whole system has.
      def tasks?(count)
        running = read('proc/loadavg')&.slice(%r{/(\d+) }, 1)
        running.nil? || running.to_i + count <= [Process.getrlimit(:NPROC).first, *task_limits].min
      end

      # Bytes of memory this process occupies, or nil.
      def own_memory
        pages = read('proc/self/statm')&.split&.fetch(1)
        pages.to_i * Etc.sysconf(Etc::SC_PAGESIZE) if pages
      end

      # Should the memory run out, this process and those it starts are killed before others that are as large:
      # a worker's work can be repeated, while its parent would take the whole run with it, or the editor go.
      def volunteer
        score = File.join(@root, 'proc/self/oom_score_adj')
        File.write(score, (File.read(score).to_i + EXPENDABLE).clamp(..1000).to_s)
      rescue SystemCallError
        nil # not Linux
      end

      private

      # A limit anywhere above a group holds for the group as well.
      def cpu_quotas
        unified = groups(nil, '').filter_map { |dir| read("#{dir}/cpu.max") }
        legacy = groups('cpu', 'cpu').filter_map do |dir|
          quota = read("#{dir}/cpu.cfs_quota_us")
          "#{quota} #{read("#{dir}/cpu.cfs_period_us")}" if quota
        end
        (unified + legacy).filter_map do |limit|
          quota, period = limit.split.map(&:to_f)
          quota / period if quota.positive? && period&.positive?
        end
      end

      # The word for none is 'max'.
      def task_limits
        limits = (groups(nil, '') + groups('pids', 'pids')).filter_map { |dir| read("#{dir}/pids.max") }
        limits.map(&:to_i).select(&:positive?)
      end

      def memory_left_in_cgroups
        unified = groups(nil, '').map { |dir| memory_left(dir, 'memory.max', 'memory.current', 'inactive_file') }
        legacy = groups('memory', 'memory').map do |dir|
          memory_left(dir, 'memory.limit_in_bytes', 'memory.usage_in_bytes', 'total_inactive_file')
        end
        (unified + legacy).compact
      end

      # Files that nobody has used lately are in the cache only until the memory is needed.
      def memory_left(dir, limit, usage, cache)
        limit = read("#{dir}/#{limit}").to_i
        return unless limit.positive? && limit < UNLIMITED

        cached = read("#{dir}/memory.stat")&.slice(/^#{cache} (\d+)/, 1)
        [limit - read("#{dir}/#{usage}").to_i + cached.to_i, 0].max
      end

      # The directories of the group this process is in and of all groups around it. Version 2 has
      # one tree, without a controller's name. A container may see its own group as the root, while
      # its path is still the host's: what is not there is skipped by those who read.
      def groups(controller, mount)
        path = memberships[controller]
        return [] unless path

        parts = path.split('/').reject(&:empty?)
        parts.size.downto(0).map { |count| File.join(CGROUPS, mount, *parts.take(count)) }
      end

      # The group's path by controller; nil stands for version 2.
      def memberships
        @memberships ||= read('proc/self/cgroup').to_s.each_line(chomp: true).with_object({}) do |line, paths|
          _, controllers, path = line.split(':', 3)
          controllers == '' ? paths[nil] = path : controllers.to_s.split(',').each { |name| paths[name] = path }
        end
      end

      # nil where there is no such file: not Linux, another version of cgroups, or no limit. That is common, and
      # `ruby -d` would show an exception for each.
      def read(path)
        path = File.join(@root, path)
        File.read(path) if File.exist?(path)
      rescue SystemCallError
        nil
      end
    end
  end
end
