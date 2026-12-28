# frozen_string_literal: true

require 'test_helper'
require 'etc'
require 'fileutils'
require 'tmpdir'

# On made-up /proc and /sys trees, as containers present them.
class MachineTest < Minitest::Test
  MEGABYTE = 1024 * 1024

  def machine(files)
    Dir.mktmpdir do |root|
      files.each do |path, content|
        FileUtils.mkdir_p(File.dirname(File.join(root, path)))
        File.write(File.join(root, path), content)
      end
      yield FastRspec::Runner::Machine.new(@root = root)
    end
  end

  def processors(files) = machine(files, &:processors)
  def free_memory(files) = machine(files, &:free_memory)

  def test_without_a_quota_every_core_counts
    unlimited = { 'proc/self/cgroup' => "0::/user\n", 'sys/fs/cgroup/user/cpu.max' => "max 100000\n" }

    assert_equal [Etc.nprocessors], [processors({}), processors(unlimited)].uniq
  end

  # The mask of a virtual machine names every CPU that it could be given.
  def test_cores_are_those_that_are_there_and_allowed
    lists = [%w[0-3 0-127], %w[0-7 2], %w[0-1,4-7 1,5-6], %w[0 0]]
    cores = lists.map do |online, allowed|
      machine({ 'sys/devices/system/cpu/online' => "#{online}\n",
                'proc/self/status' => "Name:\truby\nCpus_allowed:\tff\nCpus_allowed_list:\t#{allowed}\n" }, &:cores)
    end

    assert_equal [4, 1, 3, 1], cores
    assert_equal Etc.nprocessors, FastRspec::Runner::Machine.new.cores
  end

  # A spec_helper that requires bundler/setup may want another version of a gem than Ruby's own.
  def test_a_look_at_the_machine_loads_no_gem
    skip 'Etc is a gem on CRuby, Linux does without' unless RUBY_ENGINE == 'ruby' && File.exist?('/proc/self/status')

    code = 'machine = FastRspec::Runner::Machine.new; machine.processors; machine.own_memory; p defined?(Etc)'
    out = IO.popen([RbConfig.ruby, "-I#{FastRspec::LIB}", '-rfast_rspec/base', '-e', code], &:read)

    assert_equal "nil\n", out
  end

  # Whatever has the least to give on the way up decides, and part of a CPU counts as one.
  def test_the_tightest_quota_of_a_group_and_those_around_it_holds
    files = { 'proc/self/cgroup' => "0::/pod/app\n", 'sys/fs/cgroup/pod/app/cpu.max' => "400000 100000\n",
              'sys/fs/cgroup/pod/cpu.max' => "50000 100000\n" }

    assert_equal 1, processors(files)
  end

  # In a container of the first version /proc has the host's path and /sys the container's own files.
  def test_a_quota_of_the_first_version
    files = { 'proc/self/cgroup' => "5:memory:/docker/abc\n4:cpu,cpuacct:/docker/abc\n",
              'sys/fs/cgroup/cpu/cpu.cfs_quota_us' => "100000\n", 'sys/fs/cgroup/cpu/cpu.cfs_period_us' => "100000\n" }

    assert_equal 1, processors(files)
    assert_equal Etc.nprocessors, processors(files.merge('sys/fs/cgroup/cpu/cpu.cfs_quota_us' => "-1\n"))
  end

  def test_memory_left_is_the_least_of_what_the_system_and_the_group_have
    system = { 'proc/meminfo' => "MemTotal: 9000 kB\nMemAvailable:    8192 kB\n", 'proc/self/cgroup' => "0::/\n" }
    group = { 'sys/fs/cgroup/memory.max' => (6 * MEGABYTE).to_s, 'sys/fs/cgroup/memory.current' => (5 * MEGABYTE).to_s,
              'sys/fs/cgroup/memory.stat' => "anon 1\ninactive_file #{2 * MEGABYTE}\n" }

    assert_equal 8 * MEGABYTE, free_memory(system)
    assert_equal 3 * MEGABYTE, free_memory(system.merge(group))
    assert_nil free_memory({})
  end

  # Of either version of cgroups, and of any group around this one.
  def test_a_limit_on_processes_may_be_in_the_way
    system = { 'proc/loadavg' => "0.10 0.20 0.30 2/500 4711\n", 'proc/self/cgroup' => "0::/pod/app\n8:pids:/app\n" }
    limits = { 'sys/fs/cgroup/pod/app/pids.max' => "max\n", 'sys/fs/cgroup/pod/pids.max' => "600\n",
               'sys/fs/cgroup/pids/app/pids.max' => "550\n" }
    checks = [{}, limits.first(1).to_h, limits.first(2).to_h, limits].map do |files|
      machine(system.merge(files)) { |here| [here.tasks?(50), here.tasks?(100), here.tasks?(101)] }
    end

    assert_equal [[true] * 3, [true] * 3, [true, true, false], [true, false, false]], checks
    assert(machine({}) { |here| here.tasks?(1_000_000) }) # no Linux
  end

  # The topmost group has no limits, so it has no files for them. `ruby -d`, or `minitest -d`, would tell of each.
  def test_a_missing_file_raises_nothing
    skip 'TruffleRuby has no such event' if RUBY_ENGINE == 'truffleruby'

    raised = []
    machine('proc/loadavg' => "0.10 0.20 0.30 2/500 4711\n", 'proc/self/cgroup' => "0::/app\n") do |here|
      TracePoint.new(:raise) { |trace| raised << trace.raised_exception }.enable do
        here.tasks?(1)
        here.processors
        here.free_memory
      end
    end

    assert_empty raised
  end

  def test_no_limit_in_the_first_version_is_a_huge_one
    files = { 'proc/self/cgroup' => "5:memory:/a\n",
              'sys/fs/cgroup/memory/memory.limit_in_bytes' => "9223372036854771712\n" }

    assert_nil free_memory(files)
  end

  def test_what_a_process_adds_to_its_score_has_a_limit
    path = 'proc/self/oom_score_adj'
    after = [0, 900, 1000].map do |score|
      machine({ path => "#{score}\n" }) { |here| here.volunteer && File.read(File.join(@root, path)) }
    end

    assert_equal %w[300 1000 1000], after
    assert_nil machine({}, &:volunteer)
  end
end
