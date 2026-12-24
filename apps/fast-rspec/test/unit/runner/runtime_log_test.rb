# frozen_string_literal: true

require 'test_helper'
require 'fileutils'
require 'stringio'
require 'tmpdir'

class RuntimeLogTest < Minitest::Test
  Log = FastRspec::Runner::RuntimeLog
  Group = FastRspec::Runner::Group
  A = Group.new('a_spec.rb', '1')
  B = Group.new('b_spec.rb', '1')

  # A project with the files the groups are in, as the log forgets those that are gone.
  def in_project(content = nil)
    Dir.mktmpdir do |root|
      [A, B].each { |group| FileUtils.touch(File.join(root, group.file)) }
      Dir.mkdir(File.join(root, 'tmp'))
      path = File.join(root, 'tmp/fast_rspec/runtime.log')
      write(path, content) if content
      yield root, path
    end
  end

  # Not `Log.default`, which nobody may write to when this suite is itself divided among machines.
  def log_in(root) = Log.new(File.join(root, 'tmp/fast_rspec/runtime.log'), root: root)

  def write(path, content)
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, content)
  end

  def entry(seconds, tests: 1, failed: false, slow: {}) = Log::Entry.new(seconds, tests, failed, slow)

  # `units` are [group, tests, seconds], or with the names and times of slow tests.
  def run_of(root, units, filtered: false, failed: false, cut_short: false, clashed: nil)
    sizes = units.each_with_object(Hash.new(0)) { |(group, tests), all| all[group] += tests }
    ledger = FastRspec::Runner::Ledger.new(log_in(root), sizes, filtered: filtered)
    units.each do |group, tests, seconds, slow|
      notes = FastRspec::Runner::Notes.new
      slow&.each { |name, time| notes.took(name, time) }
      notes.failed! if failed
      notes.cut_short! if cut_short
      ledger.add(group, tests, seconds, notes)
    end
    ledger.clashed(clashed) if clashed
    ledger.save
  end

  def silently
    stderr = $stderr
    $stderr = StringIO.new
    yield
    $stderr.string
  ensure
    $stderr = stderr
  end

  def test_mark_changes_nothing_but_whether_a_group_failed # rubocop:disable Minitest/MultipleAssertions
    in_project("0.5000\t3\tA2\ta_spec.rb\t1\n\t0.4000\tslow\n") do |root, path|
      log = log_in(root)

      assert_nil log.mark(A, failed: false)
      assert_nil log.mark(B, failed: false)
      [A, B].each { |group| log.mark(group, failed: true) }
      log.save

      assert_includes File.read(path), "0.5000\t3\tFA2\ta_spec.rb\t1\n\t0.4000\tslow\n0.0000\t1\tF\tb_spec.rb\t1\n"
      log_in(root).tap { |later| later.mark(A, failed: false) }.save

      assert_includes File.read(path), "3\tA2\ta_spec.rb"
    end
  end

  # As in every Rails app, which sets both. The content may be text or bytes.
  def test_a_file_is_written_as_it_is_whatever_the_encodings
    in_project('') do |_root, path|
      code = '["…\n", "…\n".b].each { |text| FastRspec::Runner::RuntimeLog.replace_file(ARGV.first, text) }'
      command = [RbConfig.ruby, '-E', 'UTF-8:UTF-8', '-I', File.expand_path('../../../lib', __dir__),
                 '-r', 'fast_rspec/base', '-e', code, path]

      assert_empty IO.popen(command, err: %i[child out], &:read)
      assert_equal "…\n", File.read(path)
    end
  end

  # In a directory that others can write to as well. What a process of the same number has left is no obstacle.
  def test_a_link_in_the_way_is_not_followed
    in_project('') do |root, path|
      theirs = File.join(root, 'theirs')
      File.write(theirs, 'kept')
      File.symlink(theirs, "#{path}.#{Process.pid}")
      log = log_in(root)
      log.mark(A, failed: true)
      log.save

      assert_equal 'kept', File.read(theirs)
      assert_includes File.read(path), "F\ta_spec.rb"
      refute File.symlink?(path) || File.symlink?("#{path}.#{Process.pid}")
    end
  end

  def test_what_is_kept_beside_it
    in_project { |root, path| assert_equal File.join(File.dirname(path), 'x'), log_in(root).beside('x') }
    assert_nil Log.new(nil).beside('x')
    cache = FastRspec::Runner::UserCache.new('/a', { 'XDG_CACHE_HOME' => '/c' })

    assert_equal '/c/%2Fa.x', Log.new('/c/%2Fa.log', cache: cache).beside('x')
  end

  def test_units_add_up_to_their_group_however_it_was_split
    in_project do |root|
      run_of(root, [[A, 3, 1.0, { 'x' => 0.9 }], [A, 2, 0.5], [B, 1, 0.25]])
      log = log_in(root)

      assert_equal entry(1.5, tests: 5, slow: { 'x' => 0.9 }), log[A]
      assert_equal entry(0.25), log[B]
    end
  end

  def test_only_what_matters_for_a_split_is_kept_of_single_tests
    in_project do |root|
      run_of(root, [[A, 3, 100.0, { 'long' => 50.0, 'short' => 0.1 }], [B, 2, 1.0, { 'small group' => 0.9 }]])
      log = log_in(root)

      assert_equal [{ 'long' => 50.0 }, {}], [log[A].slow, log[B].slow]
    end
  end

  def test_some_tests_of_a_group_say_nothing_about_it_but_their_failure_does
    in_project do |root|
      run_of(root, [[A, 10, 5.0], [B, 10, 5.0]])
      run_of(root, [[A, 1, 0.1]], filtered: true)
      run_of(root, [[B, 10, 0.1]], failed: true, cut_short: true)
      log = log_in(root)

      assert_equal [entry(5.0, tests: 10), entry(5.0, tests: 10, failed: true)], [log[A], log[B]]
    end
  end

  # Each complete run that a group gets through brings its next chance beside others closer. Who
  # clashes again has to wait longer for the one after that.
  def test_a_group_that_clashed_is_kept_apart_for_a_number_of_runs
    in_project do |root, path|
      apart = lambda do |**options|
        run_of(root, [[A, 2, 0.1], [B, 2, 0.1]], **options)
        log_in(root)[A].apart
      end

      assert_equal 3, apart.call(clashed: A)
      assert_match(/\tA3\ta_spec.rb\t.*\t-\tb_spec.rb\t/m, File.read(path))
      unchanged = [apart.call(failed: true), apart.call(filtered: true)]

      assert_equal [3, 3, 2, 1, 0, 0, 20, 19],
                   [*unchanged, *Array.new(4) { apart.call }, apart.call(clashed: A), apart.call]
    end
  end

  # Otherwise every run would write the file, and hand out the units in another order.
  def test_a_similar_run_leaves_the_file_alone
    in_project do |root, path|
      run_of(root, [[A, 10, 5.0]])
      before = File.stat(path).ino
      run_of(root, [[A, 10, 5.4]])

      assert_equal before, File.stat(path).ino
      run_of(root, [[A, 10, 7.0]])

      assert_in_delta 7.0, log_in(root)[A].seconds
    end
  end

  def test_what_no_longer_exists_is_dropped
    in_project do |root, path|
      second = Group.new(A.file, '2')
      run_of(root, [[A, 1, 1.0], [second, 1, 1.0], [B, 1, 1.0]])
      File.delete(File.join(root, B.file))
      run_of(root, [[A, 1, 1.0]], filtered: true)

      assert_equal 1, File.foreach(path).grep(/\ta_spec\.rb\t2/).size
      run_of(root, [[A, 1, 1.0]])

      assert_equal(%w[a_spec.rb], File.foreach(path).drop(1).map { |line| line.split("\t")[3] })
    end
  end

  def test_runs_that_overlap_keep_each_others_results
    in_project do |root|
      mine = log_in(root)
      mine[A] # has read the file
      run_of(root, [[B, 1, 2.0]])
      mine.record(A, entry(1.0))
      mine.save
      log = log_in(root)

      assert_equal [1.0, 2.0], [log[A], log[B]].map(&:seconds)
    end
  end

  # Somebody else has the lock, and adds something before it is our turn.
  def test_runs_that_save_at_the_same_time_wait_for_each_other
    in_project('') do |root, path|
      mine = log_in(root)
      mine.record(A, entry(1.0))
      File.open(File.dirname(path)) do |directory|
        directory.flock(File::LOCK_EX)
        saving = Thread.new { mine.save }
        saving.join(0.2)
        write(path, "2.0\t1\t-\tb_spec.rb\t1\n")
        directory.flock(File::LOCK_UN)
        saving.join
      end

      assert_equal([1.0, 2.0], [A, B].map { |group| log_in(root)[group]&.seconds })
    end
  end

  # NFS does not lock directories. What is lost there, if two runs save in the same milliseconds, are the times and
  # marks of one of them. The next run has them again.
  def test_a_run_that_gets_no_lock_saves_what_it_has_all_the_same
    in_project("2.0\t1\t-\tb_spec.rb\t1\n") do |root, path|
      directory = File.open(File.dirname(path)) # rubocop:disable Style/FileOpen -- the log closes it
      def directory.flock(*) = raise(Errno::ENOLCK)
      open = File.method(:open) # by which TruffleRuby reads and writes whole files, too
      unlockable = lambda do |name, *rest, **options, &block|
        name == directory.path ? directory : open.call(name, *rest, **options, &block)
      end
      said = silently { File.stub(:open, unlockable) { run_of(root, [[A, 1, 1.0]]) } }

      assert_predicate directory, :closed?
      assert_equal(['', 1.0, 2.0], [said, *[A, B].map { |group| log_in(root)[group]&.seconds }])
      assert_equal %w[runtime.log], Dir.children(File.dirname(path))
    end
  end

  DAMAGE = [
    "garbage\n", "1.0\t1\t-\tb_\0spec.rb\t1\n", "1.0\t1\t-\t~nobody_of_this_name/b_spec.rb\t1\n",
    "2.0\t./old_format_spec.rb[1]\n", "2.0\t3\t-\t\xFF\t1\n", "\t9.9\tof a line that made no sense\n",
    "1.0\t0\t-\tb_spec.rb\t1\n", "#{'9' * 400}.0\t1\t-\tb_spec.rb\t1\n", "\0" * 100, "\n1.0\t1\t-\tb_sp"
  ].freeze

  def test_damage_costs_only_the_damaged_lines
    in_project("1.2500\t1\t-\ta_spec.rb\t1\n\t1.0000\tx\n#{DAMAGE.join}") do |root|
      log = log_in(root)

      assert_equal entry(1.25, slow: { 'x' => 1.0 }), log[A]
      assert_nil log[B]
      run_of(root, [[B, 1, 2.0]])

      assert_equal([1.25, 2.0], [A, B].map { |group| log_in(root)[group].seconds })
    end
  end

  def test_names_that_would_break_a_line_are_not_written
    in_project do |root, path|
      run_of(root, [[A, 2, 5.0, { "tab\there" => 2.0, 'fine' => 2.0 }], [Group.new(A.file, "two\nlines"), 1, 5.0]])

      assert_equal 3, File.foreach(path).count
      assert_equal ['fine'], log_in(root)[A].slow.keys
    end
  end

  def test_a_log_that_cannot_be_read_or_written_costs_no_run
    in_project("1.0\t1\t-\ta_spec.rb\t1\n") do |root, path|
      File.delete(path)
      Dir.mkdir(path)

      assert_includes silently { run_of(root, [[A, 1, 1.0]]) }, 'runtime log not saved'
      assert_equal [], Dir.children(File.dirname(path)) - ['runtime.log']
    end
  end

  # A read-only checkout, say: nothing the user has to hear about in every run.
  def test_no_permission_to_write_is_not_worth_a_word
    skip if Process.uid.zero?

    in_project do |root|
      File.chmod(0o500, File.join(root, 'tmp'))

      assert_equal('', silently { run_of(root, [[A, 1, 1.0]]) })
      File.chmod(0o700, File.join(root, 'tmp'))
    end
  end

  def test_an_unreadable_log_is_a_cache_miss
    skip if Process.uid.zero?

    in_project("1.0\t1\t-\ta_spec.rb\t1\n") do |root, path|
      File.chmod(0o000, path)

      silently { assert_nil log_in(root)[A] }
    end
  end

  def test_a_damaged_row_is_skipped_whatever_the_internal_encoding
    in_project("1.5\t1\t-\t\xFF\t1\n2.5\t1\t-\tb_spec.rb\t1\n") do |_root, path|
      code = 'p FastRspec::Runner::RuntimeLog.new(ARGV[0])[FastRspec::Runner::Group.new("b_spec.rb", "1")].seconds'
      lib = File.expand_path('../../../lib', __dir__)
      ruby = [RbConfig.ruby, '-E', 'UTF-8:US-ASCII', "-I#{lib}", '-rfast_rspec', '-e', code, path]
      # Without `bundle exec`'s variables: bundler itself cannot start under this encoding.
      output = IO.popen({ 'RUBYOPT' => nil, 'BUNDLER_SETUP' => nil }, ruby, &:read)

      assert_equal "2.5\n", output
    end
  end

  # The timings in the repository are for what this machine has not measured. What it has goes into its log
  # even if it takes as long as they say, or nobody could make new ones from that.
  def test_what_the_log_does_not_know_the_timings_do
    in_project do |root, path|
      write(File.join(root, Log::TIMINGS), "9.0\t1\t-\ta_spec.rb\t1\n2.0\t1\t-\tb_spec.rb\t1\n")
      run_of(root, [[A, 1, 1.0]])
      log = Log.local(root)

      assert_equal([1.0, 2.0, nil], [A, B, Group.new('c_spec.rb', '1')].map { |group| log[group]&.seconds })
      log.record(B, entry(2.0))
      log.save

      assert_equal(%w[a_spec.rb b_spec.rb], File.foreach(path).drop(1).map { |line| line.split("\t")[3] })
    end
  end

  # The same commit gives the same plan everywhere, whatever a machine has measured itself or has in its tmp/.
  def test_a_divided_suite_goes_by_the_timings_alone
    in_project("1.0\t1\t-\ta_spec.rb\t1\n1.0\t1\t-\tb_spec.rb\t1\n") do |root, _path|
      shared = [Log.shared(root)]
      write(File.join(root, Log::TIMINGS), "9.0\t1\t-\ta_spec.rb\t1\n")
      shared << Log.shared(root)

      assert_equal([[nil, nil], [9.0, nil]], shared.map { |log| [A, B].map { |group| log[group]&.seconds } })
    end
  end
end
