# frozen_string_literal: true

require 'test_helper'
require 'fileutils'
require 'stringio'
require 'tmpdir'

class TimingsTest < Minitest::Test
  Runner = FastRspec::Runner
  Log = Runner::RuntimeLog
  A, B, C = %w[a b c].map { |name| Runner::Group.new("#{name}_spec.rb", '1') }

  # A project, with the times in its log.
  def in_project(times = {})
    Dir.mktmpdir do |root|
      [A, B, C].each { |group| FileUtils.touch(File.join(root, group.file)) }
      Dir.mkdir(File.join(root, 'tmp'))
      log(root, 'tmp/fast_rspec/runtime.log', times)
      yield root
    end
  end

  # Times by group, or [seconds, tests, times of the slow tests by name].
  def log(root, path, times)
    path = File.join(root, path)
    FileUtils.rm_f(path)
    log = Log.new(path, root: root)
    times.each do |group, (seconds, tests, slow)|
      log.replace(group, Log::Entry.new(seconds, tests || 10, true, slow || {}, 3))
    end
    log.save
    path
  end

  # The exit code, what it said, and the file without its first line.
  def update(root, *files)
    out = StringIO.new
    status = nil
    _, err = capture_io { status = Runner::Timings.new(root: root, out: out).update(files) }
    path = File.join(root, Log::TIMINGS)
    [status, out.string + err, File.file?(path) ? File.readlines(path, chomp: true).drop(1) : nil]
  end

  def lines(times) = times.map { |name, seconds| "#{seconds}\t10\t-\t#{name}_spec.rb\t1" }

  def test_it_has_what_concerns_all_machines_sorted_and_rounded
    in_project(Runner::Ledger::SETUP => 0.3, B => 123.456, A => 0.012345, C => 0.0) do |root|
      status, said, content = update(root)

      assert_equal [0, lines('a' => '0.0120', 'b' => '120.0000', 'c' => '0.0000')], [status, content]
      assert_match(/3 .* 3 new or changed, 0 gone\nA single .* in b_spec\.rb, takes 120 of 120 s\./, said)
      assert_includes said, 'more than 2 machines gain nothing'
    end
  end

  # Another run, on a machine that takes three times as long for everything.
  def test_noise_and_a_slower_machine_change_nothing
    in_project(A => 1.0, B => 2.0, C => 4.0) do |root|
      before = update(root).last
      log(root, 'tmp/fast_rspec/runtime.log', A => 3.0 * 1.2, B => 6.0, C => 12.0 * 0.8)
      _, said, content = update(root)

      assert_equal before, content
      assert_includes said, '0 new or changed, 0 gone'
    end
  end

  def test_what_takes_another_share_changes_in_proportion_to_the_others
    in_project(A => 1.0, B => 2.0, C => 4.0) do |root|
      update(root)
      log(root, 'tmp/fast_rspec/runtime.log', A => 3.0, B => 6.0, C => 60.0)

      assert_equal lines('a' => '1.0000', 'b' => '2.0000', 'c' => '20.0000'), update(root).last
    end
  end

  # Then there are more of about the same kind, and the times are counted by test.
  def test_new_tests_that_take_as_long_as_the_others_change_nothing
    in_project(A => 1.0, B => 2.0, C => 4.0) do |root|
      update(root)
      log(root, 'tmp/fast_rspec/runtime.log', A => [2.0, 20], B => 2.0, C => 4.0)

      assert_equal lines('a' => '1.0000', 'b' => '2.0000', 'c' => '4.0000'), update(root).last
    end
  end

  def test_the_logs_of_all_parts_make_one
    in_project do |root|
      parts = [log(root, 'x.log', A => 1.0), log(root, 'y.log', C => 3.0, B => 2.0)]

      assert_equal lines('a' => '1.0000', 'b' => '2.0000', 'c' => '3.0000'), update(root, *parts).last
    end
  end

  # Each part has some of the tests. The next plan has to know the whole class again.
  def test_a_group_that_was_divided_is_put_together
    in_project do |root|
      parts = [[2.0, 4, { 'x' => 1.0 }], [3.0, 6, { 'y' => 0.9 }]].map.with_index do |piece, number|
        log(root, "#{number}.log", A => piece)
      end

      assert_equal ["5.0000\t10\t-\ta_spec.rb\t1", "\t1.0000\tx", "\t0.9000\ty"], update(root, *parts).last
    end
  end

  # They decide where a long group is cut. That is no matter for one with twenty times as much around it.
  def test_slow_tests_are_named_only_below_the_longest_groups
    in_project(A => [2.0, 10, { 'x' => 1.0, 'y' => 0.01 }], B => [60.0, 10, { 'z' => 30.0, 'usual' => 6.0 }]) do |root|
      assert_equal ["2.0000\t10\t-\ta_spec.rb\t1", "60.0000\t10\t-\tb_spec.rb\t1", "\t30.0000\tz"], update(root).last
    end
  end

  def test_slow_tests_change_only_if_the_group_would_be_cut_elsewhere
    slow = [{ 'x' => 4.0, 'y' => 2.0 }, { 'x' => 3.3, 'y' => 2.3 }, { 'x' => 4.1, 'y' => 3.0 }]
    in_project(A => [10.0, 10, slow[0]]) do |root|
      contents = slow.map do |times|
        log(root, 'tmp/fast_rspec/runtime.log', A => [10.0, 10, times])
        update(root).last
      end

      assert_equal contents[0], contents[1]
      assert_equal ["10.0000\t10\t-\ta_spec.rb\t1", "\t4.0000\tx", "\t3.0000\ty"], contents[2]
    end
  end

  def test_what_no_longer_exists_goes_and_what_was_not_measured_stays
    in_project(A => 1.0, Runner::Group.new(A.file, '2') => 1.0, B => 2.0, C => 3.0) do |root|
      update(root)
      File.delete(File.join(root, B.file))
      part = log(root, 'part.log', A => 1.0)

      assert_equal lines('a' => '1.0000', 'c' => '3.0000'), update(root, part).last
    end
  end

  def test_a_log_of_some_files_only_is_not_taken_for_the_whole_suite
    in_project do |root|
      files = %w[spec/a_spec.rb spec/b_spec.rb spec/spec_helper.rb test/test_helper.rb test/c_test.rb]
      FileUtils.mkdir_p(%w[spec test].map { |directory| File.join(root, directory) })
      FileUtils.touch(files.map { |file| File.join(root, file) })
      log(root, 'tmp/fast_rspec/runtime.log', Runner::Group.new('./spec/a_spec.rb', '1') => 1.0)

      assert_includes update(root)[1], 'No timings for 2 test files, such as spec/b_spec.rb.'
    end
  end

  def test_nothing_to_make_it_from
    in_project do |root|
      damaged = File.join(root, 'damaged.log')
      File.binwrite(damaged, "\xFF\0garbage")
      problems = [[], ['gone.log'], [damaged]].map { |files| update(root, *files) }

      assert_equal [[1, nil]], problems.map { |status, _, content| [status, content] }.uniq
      ['Run the whole suite once', 'no file gone.log', 'no timings in'].zip(problems) do |text, (_, said)|
        assert_includes said, text
      end
    end
  end

  def test_a_file_that_cannot_be_written_is_a_failure
    in_project(A => 1.0) do |root|
      Dir.mkdir(File.join(root, Log::TIMINGS))
      status, said = update(root)

      assert_equal 1, status
      assert_includes said, 'not written'
    end
  end
end
