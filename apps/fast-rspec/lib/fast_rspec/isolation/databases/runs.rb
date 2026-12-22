# frozen_string_literal: true

require 'digest'
require 'etc'
require 'fileutils'

module FastRspec
  module Isolation
    module Databases
      # Tells runs of one project from each other that go on at the same time, in two terminals or
      # two checkouts: with one set of clones, one run would empty or drop those the other is using.
      module Runs
        # Numbers for runs that find no place for a lock. No other run counts that far.
        UNLISTED = (100_000..999_999)

        @locks = {}
        @shared = {}

        class << self
          # Why runs cannot be told from each other; nil if they can.
          attr_reader :obstacle

          # 1 for a run that has the clones of this database to itself, 2 for one that started
          # beside it, and so on: the first number the block agrees to that no other run has. Kept
          # for as long as the process lives, however it ends.
          def number(identity, &free)
            held, file = @locks[identity]
            return held if held && yield(held)

            file&.close
            path = path(identity)
            number, = @locks[identity] = (1..).lazy.select(&free).filter_map { |run| lock(path, run) }.first
            number
          rescue SystemCallError => e
            @obstacle = e.message
            number, = @locks[identity] = [unlisted(&free)]
            number
          end

          # For databases that all runs share. True for a run that has them to itself. Any that starts now
          # waits here until that says that they are ready.
          def alone?(identity)
            file = @shared[identity] ||= lock_file("#{path(identity)}.named")
            return true if file.flock(File::LOCK_EX | File::LOCK_NB)

            file.flock(File::LOCK_SH)
            false
          rescue SystemCallError => e
            @obstacle = e.message
            true
          end

          # From now on, and for as long as the process lives, no other run has them to itself.
          def share(identity) = @shared[identity]&.flock(File::LOCK_SH)

          private

          # Not by Kernel#rand: runs with the same seed would get the same.
          def unlisted
            random = Random.new
            number = random.rand(UNLISTED) until number && yield(number)
            number
          end

          # The file stays open, which is what holds the lock; workers inherit it.
          def lock(path, run)
            file = lock_file("#{path}.#{run}")
            return [run, file] if file.flock(File::LOCK_EX | File::LOCK_NB)

            file.close
          end

          def lock_file(path) = File.new(path, File::RDWR | File::CREAT, 0o600)

          def path(identity) = File.join(directory, Digest::SHA256.hexdigest(identity.inspect)[0, 16])

          # Not Dir.tmpdir, which differs between shells.
          def directory = File.join(Etc.systmpdir, "fast_rspec-#{Process.uid}").tap { |path| FileUtils.mkdir_p(path) }
        end
      end
    end
  end
end
