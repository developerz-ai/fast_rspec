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
            number
          rescue SystemCallError => e
            @obstacle = e.message
            number, = @locks[identity] = [unlisted(&free), nil]
            number
          end

          # For databases that all runs share. True for a run that has them to itself, and nil if nothing tells.
          # Any that starts now waits here until that says that they are ready. The block is as above.
          def alone?(identity, &)
            file = @shared[identity] ||= lock_file("#{path(identity)}.named")
            if file.flock(File::LOCK_EX | File::LOCK_NB)
              settle(file, &)
              return true
            end

            file.flock(File::LOCK_SH)
            false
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
              file.truncate(0)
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
            file = lock_file("#{path}.#{run}")
            free = file.flock(File::LOCK_EX | File::LOCK_NB) && settle(file) { |unfinished| yield(run, unfinished) }
            return [run, file] if free

            file.close
          end

          def lock_file(path)
            File.new(path, File::RDWR | File::CREAT | File::APPEND, 0o600).tap { |file| file.sync = true }
          end

          def path(identity) = File.join(directory, Digest::SHA256.hexdigest(identity.inspect)[0, 16])

          # Not Dir.tmpdir, which differs between shells.
          def directory = File.join(Etc.systmpdir, "fast_rspec-#{Process.uid}").tap { |path| FileUtils.mkdir_p(path) }
        end
      end
    end
  end
end
