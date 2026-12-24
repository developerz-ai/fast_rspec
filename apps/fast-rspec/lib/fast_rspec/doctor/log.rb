# frozen_string_literal: true

module FastRspec
  class Doctor
    # Says what `--fix` changes, as soon as it is done, and at the end what it has left alone and why.
    class Log
      def initialize(out)
        @out = out
        @kept = []
        @dirty = {}
      end

      # The block returns the file with its changes, which are written here. Returns whether that was possible.
      def change(file, *changes)
        source = yield
        @dirty[file] = source.uncommitted? unless @dirty.key?(file) # after the first change it is
        source.save
        note = '. Your own uncommitted changes in it are still there' if @dirty[file]
        say(*changes.map { |change| "#{file}: #{change}#{note}" })
        true
      rescue Source::Kept, SystemCallError => e
        keep("#{file}: #{e.message}")
        false
      end

      def keep(reason) = @kept |= [reason]

      def finish
        @out.puts('Nothing changed.') unless @said
        @out.puts('', 'Left alone:', *@kept.map { |reason| "  - #{reason}" }) if @kept.any?
        @out.puts('')
      end

      private

      def say(*lines)
        @out.puts('Changed:') unless @said
        @said = true
        @out.puts(*lines.map { |line| "  - #{line}" })
      end
    end
  end
end
