# frozen_string_literal: true

require 'tmpdir'
require 'fast_rspec/isolation'

# The files by which runs know of each other are in a directory that every user of the machine can write to.
class RunsTest < Minitest::Test
  Runs = FastRspec::Isolation::Databases::Runs
  LONG_AGO = Time.at(0)

  # As a process has it that begins now, on a system whose temporary files are here.
  def fresh_runs(place)
    Runs.dup.tap do |runs|
      { :@locks => {}, :@shared => {}, :@taken => nil, :@obstacle => nil }.each do |name, value|
        runs.instance_variable_set(name, value)
      end
      runs.singleton_class.prepend(Module.new do
        define_method(:shared_place) { place }
        private :shared_place
      end)
    end
  end

  # Of a run that is over at once. Leaves the path of its lock.
  def number(place)
    runs = fresh_runs(place)
    number = runs.number('a server') { true }
    file = runs.instance_variable_get(:@locks)['a server'].last
    @lock = file.path
    file.close
    number
  end

  def lock_of_a_run(place)
    number(place)
    @lock
  end

  def in_place(&) = Dir.mktmpdir(&)

  def refuses?(runs) = runs.number('a server') { true } >= Runs::UNLISTED.begin

  def test_nobody_else_can_look_into_the_directory
    in_place do |place|
      directory = File.dirname(lock_of_a_run(place))

      assert_equal(0o700, File.stat(directory).mode & 0o777)
      [0o775, 0o777].each do |mode| # as version 1.0.2 made it
        File.chmod(mode, directory)

        assert_equal(1, number(place))
        assert_equal(0o700, File.stat(directory).mode & 0o777)
      end
    end
  end

  # Somebody has made it first, and may do with it what they like. Without root nothing here belongs to another, so
  # this has a link, which its owner can also lead somewhere else at any time.
  def test_a_directory_that_is_not_ours
    in_place do |place|
      Dir.mkdir(theirs = File.join(place, 'theirs'))
      File.symlink(theirs, File.dirname(lock_of_a_run(File.join(place, 'elsewhere'))).sub('elsewhere/', ''))
      runs = fresh_runs(place)

      assert(refuses?(runs))
      assert_match(/not permitted.*fast_rspec-\d+ is not a directory of this user/, runs.obstacle)
      assert_equal([nil, []], [runs.alone?('a server') { true }, Dir.children(theirs)])
    end
  end

  { 'link' => :symlink, 'second name' => :link }.each do |what, make|
    define_method(:"test_a_#{what.tr(' ', '_')}_of_another_file_in_the_place_of_a_lock") do
      in_place do |place|
        lock = lock_of_a_run(place)
        File.delete(lock)
        File.write(file = File.join(place, 'thesis'), 'chapter 1')
        File.public_send(make, file, lock)
        runs = fresh_runs(place)

        assert(refuses?(runs))
        runs.begin('a server', 'app_test_0')

        assert_match(/is not a file of this user alone/, runs.obstacle)
        assert_equal('chapter 1', File.read(file))
      end
    end
  end

  def files(place, names, content: '', time: LONG_AGO)
    directory = File.dirname(lock_of_a_run(place))
    names.map do |name|
      File.join(directory, name).tap do |path|
        File.write(path, content)
        File.utime(time, time, path)
      end
    end
  end

  def test_files_of_runs_that_are_long_over_are_taken_away
    in_place do |place|
      old = files(place, ["#{'a' * 16}.1", "#{'a' * 16}.2", "#{'b' * 16}.named"], content: %(+"x"\n-"x"\n))
      kept = [*files(place, ["#{'c' * 16}.1"], content: %(+"app_test_0"\n)), # what a killed run has left
              *files(place, ["#{'d' * 16}.1"], time: Time.now - (Runs::LONG_OVER / 2)),
              *files(place, %w[notes 1234.1 aaaaaaaaaaaaaaaa.1.txt])]
      number(place)

      assert_equal(kept, (old + kept).select { |path| File.exist?(path) })
    end
  end

  # Empty before and after, which must not make it look as if nobody had used it.
  def test_the_file_of_a_run_is_as_new_as_the_run
    in_place do |place|
      File.utime(LONG_AGO, LONG_AGO, lock = lock_of_a_run(place))
      number(place)

      assert_in_delta(Time.now, File.mtime(lock), 60)
    end
  end

  def test_a_file_that_a_run_has_locked_stays_however_old_it_is
    in_place do |place|
      in_use, shared = files(place, ["#{'a' * 16}.1", "#{'a' * 16}.named"]).map { |path| File.new(path) }
      [in_use.flock(File::LOCK_EX), shared.flock(File::LOCK_SH)]
      number(place)

      assert_equal([true, true], [in_use, shared].map { |file| File.exist?(file.path) })
      [in_use, shared].each(&:close)
    end
  end

  def test_a_run_takes_only_a_few_of_them_away
    in_place do |place|
      old = files(place, Array.new(Runs::TAKEN + 5) { |id| format('%016x.1', id) })
      left = Array.new(3) do
        number(place)
        old.count { |path| File.exist?(path) }
      end

      assert_equal([5, 0, 0], left)
    end
  end

  # One takes the file away right after the other has opened it.
  def test_a_file_that_is_taken_away_while_a_run_begins
    in_place do |place|
      lock = lock_of_a_run(place)
      { number: lock, alone?: lock.sub(/1\z/, 'named') }.each do |question, path|
        runs = fresh_runs(place)
        taken = false
        runs.singleton_class.prepend(Module.new do
          define_method(:lock_file) do |file|
            super(file).tap do
              next if taken || file != path

              File.delete(path)
              taken = true
            end
          end
          private :lock_file
        end)

        assert_includes([1, true], runs.public_send(question, 'a server') { true })
        assert(taken)
        File.open(path) { |file| refute(file.flock(File::LOCK_EX | File::LOCK_NB), "nothing locks #{path}") }
      end
    end
  end

  # Version 1.0.2 does not look again. What it has opened is locked, so it goes on to the next number, and where it
  # would wait for the lock, it gets a share.
  def test_a_file_that_is_taken_away_while_a_run_of_an_older_version_begins
    in_place do |place|
      opened = files(place, ["#{'a' * 16}.1", "#{'a' * 16}.named"]).map { |path| File.new(path, File::RDWR) }
      runs = fresh_runs(place)
      runs.number('a server') { true }

      assert_equal([0, 0], opened.map { |file| file.stat.nlink })
      assert_equal([false, false], opened.map { |file| file.flock(File::LOCK_EX | File::LOCK_NB) })
      assert_equal(0, opened.last.flock(File::LOCK_SH | File::LOCK_NB))
      runs.instance_variable_get(:@taken).each(&:close)
      opened.each(&:close)
    end
  end
end
