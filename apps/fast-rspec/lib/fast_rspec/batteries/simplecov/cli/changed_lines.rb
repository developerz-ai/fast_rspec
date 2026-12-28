# frozen_string_literal: true

module SimpleCov
  module CLI
    # Which lines differ from where a branch began, in files that git knows or would add.
    class ChangedLines
      # The user's own settings change what a diff looks like.
      PLAIN = %w[--unified=0 --inter-hunk-context=0 --no-color --no-ext-diff --no-textconv --no-relative
                 --src-prefix=a/ --dst-prefix=b/].freeze
      HUNK = /^@@ -\S+ \+(\d+)(?:,(\d+))? @@/n
      ESCAPES = { 'a' => "\a", 'b' => "\b", 'f' => "\f", 'n' => "\n", 'r' => "\r", 't' => "\t", 'v' => "\v" }.freeze
      # On any system.
      NOWHERE = '/dev/null' # rubocop:disable Style/FileNull
      private_constant :PLAIN, :HUNK, :ESCAPES, :NOWHERE

      def initialize(root, base, find_renames: false)
        @root = root
        @base = base
        @find_renames = find_renames
      end

      # Path from the root => line numbers, or :all for a file that was never added.
      def to_h = parse(diff).merge(untracked.to_h { |path| [path, :all] })

      private

      def diff
        Git.call('-C', @root, '-c', 'core.quotePath=false', 'diff', *PLAIN,
                 @find_renames ? '--find-renames' : '--no-renames', '--merge-base', @base, '--')
      end

      def untracked
        paths = Git.call('-C', @root, 'ls-files', '--others', '--exclude-standard', '-z').split("\0")
        paths.map { |path| Git.text(path) }
      rescue Git::Failed
        [] # the rest can still be told
      end

      def parse(diff)
        diff.split(/^(?=diff --git )/n).each_with_object({}) do |file, changed|
          # An added line `++ b/x` looks like a name, but that comes ahead of the first hunk.
          name = file.partition(/^@@ /n).first[/^\+\+\+ (.*)/n, 1]
          path = path_of(name) if name
          lines = file.scan(HUNK).flat_map { |first, count| (first.to_i...(first.to_i + (count || 1).to_i)).to_a }
          changed[path] = lines if path && lines.any?
        end
      end

      # nil for a file that is gone. Behind a name with a space git puts a tab.
      def path_of(name)
        name = name.delete_suffix("\t")
        name = unquote(name[1..-2]) if name.match?(/\A".*"\z/n)
        Git.text(name.delete_prefix('b/')) unless name == NOWHERE
      end

      # As in C: a quote, a backslash or a control character, or a byte in octal.
      def unquote(name)
        name.gsub(/\\([0-7]{3}|.)/n) do |escape|
          code = escape.delete_prefix('\\')
          code.size == 3 ? code.oct.chr : ESCAPES.fetch(code, code).b
        end
      end
    end
  end
end
