# frozen_string_literal: true

require 'test_helper'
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
