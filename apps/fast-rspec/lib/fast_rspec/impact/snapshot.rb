# frozen_string_literal: true

require 'digest'

module FastRspec
  module Impact
    # The content of the project's files at one moment, as a digest for each by the name that it has in the Tree.
    class Snapshot
      # Seconds after which the time of the last change to a file is sure to differ from that of the next one.
      SETTLED = 2

      # By path, what tells one state of a file from another, and its digest. See `remember`.
      KNOWN = {} # rubocop:disable Style/MutableConstant
      private_constant :KNOWN

      attr_reader :digests

      def initialize(tree)
        @tree = tree
        @begun = Time.now
        @digests = {}
        @kept = {}
        tree.each do |path, name, stat|
          digest = digest_of(path, stat) if stat.file?
          @digests[name] = digest if digest
        end
      end

      # Spares the snapshots to come, in this process and in those forked from it, reading files that have not changed.
      def remember
        @tree.each do |path, name, stat|
          KNOWN[path] = [state(stat), @digests[name]] if stat.file? && stat.ctime < @begun - SETTLED
        end
      end

      def root = @tree.root

      # The same files, and those that have come since, as they are now.
      def renewed
        outside = @digests.keys.select { |name| name.start_with?('/') }
        Snapshot.new(Tree.new(root, outside: @tree.outside | outside))
      end

      # What a file that Ruby has loaded is called here: also one that has come since. Nil for one of a gem, or
      # of what the Tree leaves out.
      def name_of(path)
        name = path.delete_prefix("#{root}/")
        return name if @digests.key?(name)
        return if name == path ? !path.start_with?('/') || foreign?(path) : @tree.left_out?(name)
        return name if name != path

        # Nobody knew of a file outside before it was loaded.
        content = content(path)
        content && (@digests[name] = digest(content)) && name
      end

      # The name of a file that was here at the beginning.
      def known(path)
        name = File.expand_path(path).delete_prefix("#{root}/")
        name if @digests.key?(name)
      end

      # Nil for a file that is gone. What it is now, unless it has been kept.
      def read(name) = @kept[name] || content(File.expand_path(name, root))

      # Has the content of these files at hand from here on, whoever edits them. Not of one that is another already.
      def keep(names)
        names.each do |name|
          content = read(name)
          @kept[name] = content if content && digest(content) == @digests[name]
        end
      end

      def kept?(name) = @kept.key?(name)

      private

      def digest_of(path, stat)
        state, digest = KNOWN[path]
        return digest if state && state == state(stat)

        content = content(path)
        content && digest(content)
      end

      def state(stat) = [stat.ctime, stat.size, stat.ino]

      def digest(content) = Digest::SHA256.hexdigest(content)[0, 32]

      def content(path)
        File.binread(path)
      rescue SystemCallError
        nil
      end

      # Ours, too, if we are not a gem that is part of the project.
      def foreign?(path) = path.start_with?(LIB) || Tree.of_a_gem?(path)
    end
  end
end
