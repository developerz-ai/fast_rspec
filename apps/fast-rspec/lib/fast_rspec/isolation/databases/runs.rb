# frozen_string_literal: true

require 'digest'
require 'etc'
require 'fileutils'

module FastRspec
  module Isolation
    module Databases
      # Tells runs of one project from each other that go on at the same time, in two terminals or
      # two checkouts: with one set of clones, one run would empty or drop those the other is using.
      #
      # The file that is the lock also has the names of what its run is making and nobody could tell from
      # somebody else's yet. Whoever gets the lock next knows by them what a killed run has left.
      module Runs
        # Numbers for runs that find no place for a lock. No other run counts that far, and these are so many that
        # no two runs draw the same.
        UNLISTED = ((10**14)...(10**15))

        # The file stays when the run is over, and most are never asked for again: a server that was started anew
        # is another one. So each run takes a few old ones away. Seconds, and how many files it looks at and takes.
        LONG_OVER = 7 * 24 * 60 * 60
        LOOKED_AT = 200
        TAKEN = 16
        NAME = /\A\h{16}\.(?:\d+|named)\z/

        @locks = {}
        @shared = {}

        class << self
          # Why runs cannot be told from each other; nil if they can.
          attr_reader :obstacle

          # 1 for a run that has the clones of this database to itself, 2 for one that started
          # beside it, and so on: the first number no other run has that the block agrees to. Kept
          # for as long as the process lives, however it ends. The block also gets the names of what
          # was left unfinished, and takes out those that are settled.
          def number(identity, &free)
            held, file = @locks[identity]
            return held if held && settle(file) { |unfinished| yield(held, unfinished) }

            file&.close
            path = path(identity)
            number, = @locks[identity] = (1..).lazy.filter_map { |run| lock(path, run, &free) }.first
            clear_away(File.dirname(path))
            number
          rescue SystemCallError => e
            @obstacle = e.message
            number, = @locks[identity] = [unlisted(&free), nil]
            number
          end

          # For databases that all runs share. True for a run that has them to itself, and nil if nothing tells.
          # Any that starts now waits here until that says that they are ready. The block is as above.
          def alone?(identity, &)
            path = "#{path(identity)}.named"
            alone = nil
            until_in_place(path) do
              file = @shared[identity] ||= lock_file(path)
              alone = file.flock(File::LOCK_EX | File::LOCK_NB) ? true : false
              file.flock(File::LOCK_SH) unless alone
              in_place?(file, path) ? file : @shared.delete(identity).close
            end
            settle(@shared[identity], &) if alone
            alone
          rescue SystemCallError => e
            @obstacle = e.message
            nil
          end

          # From now on, and for as long as the process lives, no other run has them to itself.
          def share(identity) = @shared[identity]&.flock(File::LOCK_SH)

          # Before something is made under this name, and when it is complete or gone.
          def begin(identity, name) = note(identity, "+#{name.dump}")
          def finish(identity, name) = note(identity, "-#{name.dump}")

          private

          # Without a note, for want of space say, what a killed run leaves stays where it is.
          def note(identity, line)
            file = @locks[identity]&.last || @shared[identity]
            file&.write("#{line}\n") # workers share the file, and nothing may wait in one's buffer
          rescue SystemCallError => e
            Isolation.debug("#{file.path} cannot be written to: #{e.message}")
          end

          def settle(file)
            return yield([]) unless file

            unfinished = read(file)
            yield(unfinished).tap do
              file.truncate(0) # sets the time by which it is `long_over?` one day, also if it is empty already
              unfinished.each { |name| file.write("+#{name.dump}\n") }
            end
          end

          # A line may be cut off, if the power failed or the disk was full. What it named is not known then.
          def read(file)
            file.rewind
            file.each_line(chomp: true).with_object([]) do |line, names|
              name = line[1..].to_s.undump
              line.start_with?('+') ? names << name : names.delete(name)
            rescue RuntimeError
              next
            end
          end

          # Not by Kernel#rand: runs with the same seed would get the same.
          def unlisted
            random = Random.new
            number = random.rand(UNLISTED) until number && yield(number, [])
            number
          end

          # The file stays open, which is what holds the lock; workers inherit it.
          def lock(path, run)
            free = nil
            file = until_in_place(name = "#{path}.#{run}") do
              file = lock_file(name)
              free = file.flock(File::LOCK_EX | File::LOCK_NB)
              in_place?(file, name) ? file : file.close
            end
            return [run, file] if free && settle(file) { |unfinished| yield(run, unfinished) }

            file.close
          end

          # Another run may have taken a file away between our opening it and locking it. The next one would make a new
          # file by that name, and find it unlocked. So the block does both again; not for ever, should a file system
          # give a file another number each time.
          def until_in_place(path, &) = 10.times.lazy.filter_map(&).first || raise(Errno::ESTALE, path)

          def in_place?(file, path)
            File.lstat(path).ino == file.stat.ino
          rescue Errno::ENOENT
            false
          end

          def lock_file(path)
            check(path)
            File.new(path, File::RDWR | File::CREAT | File::APPEND, 0o600).tap { |file| file.sync = true }
          end

          # What others have put there while they could may lead to any file of ours, which we would write to.
          def check(path)
            stat = File.lstat(path)
            return if stat.file? && stat.owned? && stat.nlink < 2

            raise Errno::EPERM, "#{path} is not a file of this user alone"
          rescue Errno::ENOENT
            nil
          end

          def path(identity) = File.join(directory, Digest::SHA256.hexdigest(identity.inspect)[0, 16])

          # Not Dir.tmpdir, which differs between shells.
          def shared_place = Etc.systmpdir

          # Everybody knows what ours is called and can be the first to make it. One of version 1.0.2 or before may be
          # open to a group, or to all.
          def directory
            FileUtils.mkdir_p(shared_place)
            path = File.join(shared_place, "fast_rspec-#{Process.uid}")
            begin
              Dir.mkdir(path, 0o700)
            rescue Errno::EEXIST
              nil
            end
            stat = File.lstat(path)
            raise Errno::EPERM, "#{path} is not a directory of this user" unless stat.directory? && stat.owned?

            File.chmod(0o700, path) if stat.mode.anybits?(0o077)
            path
          end

          # Once in a process, after it has its own lock. At random, as nothing cheap tells which files are old. Those
          # taken away stay open for as long as the process lives.
          def clear_away(directory)
            return if @taken

            @taken = []
            names = Dir.children(directory).grep(NAME).sample(LOOKED_AT, random: Random.new)
            @taken = names.lazy.filter_map { |name| take_away(File.join(directory, name)) }.first(TAKEN)
          rescue SystemCallError => e
            Isolation.debug("old locks are not cleared away: #{e.message}")
          end

          # Only if its run is over and has left nothing unfinished. Returns the file, still open and locked: versions
          # up to 1.0.2 do not ask whether what they have opened is still `in_place?`. A run of theirs that is just
          # beginning takes it for that of another run, then.
          def take_away(path)
            check(path)
            return unless long_over?(File.lstat(path))

            file = File.new(path, File::RDWR)
            return file.close unless file.flock(File::LOCK_EX | File::LOCK_NB) && in_place?(file, path) &&
                                     long_over?(file.stat) && read(file).empty?

            File.delete(path)
            # Others wait there until they may share it.
            file.flock(File::LOCK_SH | File::LOCK_NB) if path.end_with?('.named')
            file
          rescue SystemCallError
            nil # another run was quicker, or it is not ours
          end

          # Tests change what Time.now says.
          def long_over?(stat) = stat.mtime.to_f < Process.clock_gettime(Process::CLOCK_REALTIME) - LONG_OVER
        end
      end
    end
  end
end
