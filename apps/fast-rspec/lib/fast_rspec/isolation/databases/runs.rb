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
        @locks = {}

        class << self
          # 1 for a run that has the clones of this database to itself, 2 for one that started
          # beside it, and so on: the first number the block agrees to that no other run has. Kept
          # for as long as the process lives, however it ends.
          def number(identity, &free)
            held, file = @locks[identity]
            return held if held && yield(held)

            file&.close
            path = File.join(directory, Digest::SHA256.hexdigest(identity.inspect)[0, 16])
            number, = @locks[identity] = (1..).lazy.select(&free).filter_map { |run| lock(path, run) }.first
            number
          rescue SystemCallError => e
            Isolation.debug("cannot tell whether another run uses the same databases: #{e.message}")
            (1..).find(&free)
          end

          private

          # The file stays open, which is what holds the lock; workers inherit it.
          def lock(path, run)
            file = File.new("#{path}.#{run}", File::RDWR | File::CREAT, 0o600)
            return [run, file] if file.flock(File::LOCK_EX | File::LOCK_NB)

            file.close
          end

          # Not Dir.tmpdir, which differs between shells.
          def directory = File.join(Etc.systmpdir, "fast_rspec-#{Process.uid}").tap { |path| FileUtils.mkdir_p(path) }
        end
      end
    end
  end
end
