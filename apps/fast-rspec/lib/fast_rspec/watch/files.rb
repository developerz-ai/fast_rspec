# frozen_string_literal: true

module FastRspec
  class Watch
    # Notices which of the project's files change, by the time of their last change. Ruby cannot have the system tell,
    # and to look at 20,000 files takes 60 ms: too much to do so several times a second, all day.
    class Files
      # The last ones to change are looked at every time: whoever works on them will save them again. The others get
      # their turn, so many at a time.
      RECENT = 200
      OTHERS = 1000

      def initialize(tree)
        @tree = tree
        look
      end

      def of?(tree) = @tree.root == tree.root && @tree.outside == tree.outside

      # The names of those that have changed, come or gone since the last time.
      def changed
        return [] if @recent.all? { |path| same?(path) } && @others.rotate!.first.to_a.all? { |path| same?(path) }

        before = @times
        look
        paths = (before.keys | @times.keys).reject { |path| before[path] == @times[path] || File.directory?(path) }
        paths.map { |path| path.delete_prefix("#{@tree.root}/") }
      end

      private

      # By path. The directories are in there for the files that are new.
      def look
        @times = {}
        @tree.each { |path, _name, stat| @times[path] = stat.mtime }
        @recent = @times.max_by(RECENT, &:last).map(&:first)
        @others = (@times.keys - @recent).each_slice(OTHERS).to_a
      end

      def same?(path)
        File.mtime(path) == @times[path]
      rescue SystemCallError
        false
      end
    end
  end
end
