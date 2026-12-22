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
        @mutex = Mutex.new

        class << self
          # 1 for a run that has the clones of this database to itself, 2 for one that started
          # beside it, and so on. Kept for as long as the process lives, however it ends.
          def number(key)
            number, = @mutex.synchronize do
              @locks[key] ||= take(File.join(directory, Digest::SHA256.hexdigest(key.inspect)[0, 16]))
            end
            number
          rescue SystemCallError => e
            raise Error, "cannot acquire database isolation lock: #{e.message}"
          end

          private

          # The file stays open, which is what holds the lock; workers inherit it.
          def take(path)
            (1..).each do |number|
              file = File.new("#{path}.#{number}", File::RDWR | File::CREAT, 0o600)
              return [number, file] if file.flock(File::LOCK_EX | File::LOCK_NB)

              file.close
            rescue StandardError
              file&.close
              raise
            end
          end

          # Not Dir.tmpdir, which differs between shells.
          def directory = File.join(Etc.systmpdir, "fast_rspec-#{Process.uid}").tap { |path| FileUtils.mkdir_p(path) }
        end
      end
    end
  end
end
