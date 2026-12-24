# frozen_string_literal: true

require 'test_helper'
require 'fast_rspec/cli'
require 'fast_rspec/impact'
require 'fileutils'
require 'tmpdir'

class RunnerFailuresTest < Minitest::Test
  Failures = FastRspec::Runner::Partition::Failures
  Log = FastRspec::Runner::RuntimeLog
  Group = FastRspec::Runner::Group

  def test_the_groups_that_failed_and_no_others
    in_project(%w[A ATest] => true, %w[A Other] => false, %w[B BTest] => false) do |failures|
      items = [Group.new('A', 'ATest'), Group.new('A', 'Other'), Group.new('B', 'BTest'), Group.new('C', 'CTest')]

      assert_equal %w[A], failures.files
      assert_equal [[items.first, nil]], failures.select(items, chunks: nil) { |group| [group, []] }
    end
  end

  # And what is known of them stays, but for one that is no longer in the file.
  def test_the_log_keeps_what_does_not_run
    in_project(%w[A ATest] => true, %w[A Other] => false, %w[A Gone] => true) do |failures|
      FileUtils.touch('A', mtime: Time.now - 120)
      items = [Group.new('A', 'ATest'), Group.new('A', 'Other')]
      ledger = FastRspec::Runner::Ledger.new(failures.log(Dir.pwd), { items.first => 1 }, filtered: false)
      chosen(failures, items)
      ledger.add(items.first, 1, 0.1, FastRspec::Runner::Notes.new)
      ledger.save

      assert_equal items, Log.local.to_h.keys - [FastRspec::Runner::Ledger::SETUP]
      assert_empty Failures.new.files
    end
  end

  # RSpec's groups are called by their place in the file: what was the second one may be the first by now.
  def test_all_of_a_file_whose_groups_may_be_others
    items = [Group.new('A', '1'), Group.new('A', '2'), Group.new('B', '1')]
    log = { %w[A 1] => true, %w[A 2] => false, %w[B 1] => false }

    assert_equal items.first(1), in_project(log) { |failures| chosen(failures, items) }
    [log.except(%w[A 2]), { **log, %w[A 3] => false }, log.merge(%w[A 1] => false, %w[A 3] => true)].each do |other|
      assert_equal items.first(2), in_project(other) { |failures| chosen(failures, items) }
    end
    edited = in_project(log) do |failures|
      FileUtils.touch('A', mtime: Time.now + 60)
      chosen(failures, items)
    end

    assert_equal items.first(2), edited
  end

  # Classes of one name are numbered as they are loaded. In the run that failed, B may have been the first file.
  def test_all_classes_of_a_name_that_several_have
    items = [%w[A Order], %w[B Order~2], %w[B Order~3], %w[B Cart], %w[C CTest]].map { |names| Group.new(*names) }
    ran = [%w[B Order], %w[B Order~2], %w[A Order], %w[B Cart]].map do |failed|
      log = { **items.to_h { |group| [group.to_a, false] }, failed => true }
      in_project(log) { |failures| chosen(failures, items).map(&:to_a) }
    end

    assert_equal [items.first(4).map(&:to_a)] * 2, ran.first(2)
    assert_equal [[%w[A Order]], [%w[B Cart]]], ran.last(2)
  end

  def test_what_is_not_found_may_be_whatever_the_log_does_not_know
    items = [Group.new('A', '#<Policy:0x00007e2>'), Group.new('A', 'ATest'), Group.new('B', 'BTest')]

    in_project(%w[A #<Policy:0x00007e1>] => true, %w[A ATest] => false, %w[B BTest] => false) do |failures|
      assert_equal items.first(2), chosen(failures, items)
    end
    in_project(%w[C Gone] => true, %w[A ATest] => false, %w[B BTest] => false) do |failures|
      assert_equal items.first(1), chosen(failures, items)
    end
  end

  def test_nothing_to_run # rubocop:disable Minitest/MultipleAssertions
    in_project(%w[A ATest] => false) do |failures|
      refute_predicate failures, :unknown?
      assert_match(/\Anothing to run/, failures.summary)
    end
    in_project({}) do |failures|
      assert_predicate failures, :unknown?
      assert_match(/\Anothing is known/, failures.summary)
    end
  end

  def test_arguments_for_each_suite
    groups = { %w[./spec/a_spec.rb 1] => true, %w[test/a_test.rb ATest] => true, %w[test/system/b_test.rb B] => true }
    in_project(groups) do |failures|
      suites = [suite(:rspec), suite(:minitest, '-v'), suite(:minitest, 'test/a_test.rb'), suite(:rspec, 'spec/models')]

      # Only Minitest's classes may be spread over other files.
      assert_equal [[:rspec, %w[spec/a_spec.rb]], [:minitest, %w[-v]], [:minitest, %w[test/a_test.rb]]],
                   failures.narrow(suites)
      FileUtils.mkdir('bin')
      FileUtils.touch('bin/rails')

      # Which leaves out system tests unless it is asked for them.
      assert_equal [[:minitest, %w[-v test/a_test.rb test/system/b_test.rb]]], failures.narrow([suite(:minitest, '-v')])
    end
  end

  def test_what_it_says
    group = { %w[./spec/a_spec.rb 1] => true }
    in_project(group) do |failures|
      failures.narrow([suite(:rspec)])

      assert_equal '1 test class or group in spec/a_spec.rb', failures.summary
    end
    in_project(group) do |failures|
      assert_empty failures.narrow([suite(:rspec, 'spec/models')])
      assert_match(/others that failed: .*a_spec.rb/, failures.summary)
    end
  end

  # A log of its own would leave the failures in the other one for ever.
  def test_the_run_goes_on_with_the_same_log
    in_project(%w[A ATest] => true) do |failures|
      log = failures.log(Dir.pwd)

      refute_predicate failures, :measured?
      log.mark(Group.new('A', 'ATest'), failed: false)
      log.save

      assert_predicate failures, :measured?
      assert_empty Failures.new.files
    end
  end

  private

  def chosen(failures, items) = failures.select(items) { |group| [group, []] }.map(&:first)

  def suite(framework, *args)
    paths = args.each_index.select { |index| args[index].match?(/\A(spec|test)/) }
    FastRspec::Impact::Suite.new(framework, args, paths)
  end

  # By file and name whether a group failed.
  def in_project(groups)
    Dir.mktmpdir do |dir|
      Dir.chdir(File.realpath(dir)) do
        FileUtils.mkdir_p(%w[tmp spec/models])
        log = Log.local
        groups.each do |(file, name), failed|
          FileUtils.mkdir_p(File.dirname(file))
          FileUtils.touch(file, mtime: Time.now - 60)
          log.record(Group.new(file, name), Log::Entry.new(0.1, 1, failed, {}))
        end
        log.save
        yield Failures.new
      end
    end
  end
end
