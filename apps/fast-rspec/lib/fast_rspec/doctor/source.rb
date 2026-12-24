# frozen_string_literal: true

require 'ripper'

module FastRspec
  class Doctor
    # A Ruby file of the project as the bytes it has. An edit leaves all others as they are, whatever the encoding and
    # the line ends.
    class Source
      # Its message says why a file is left as it is.
      class Kept < Error; end

      BOM = "\xEF\xBB\xBF".b.freeze
      # What only counts above the first line of code.
      MAGIC = /
        \A\#(?:!|.*(?:coding|\b(?:frozen_string_literal|warn_indent|shareable_constant_value|typed|rbs_inline))\s*[:=])
      /x
      # A line of its own, with the line above and below at the same level. In `begin` it may be allowed to fail.
      PLAIN_REQUIRE = /^require[ (]['"]%s['"]\)?[ \t]*(?:#.*)?(?:\r?\n|\z)/

      NEW_FILE = File::WRONLY | File::CREAT | File::EXCL | File::BINARY # TruffleRuby does not know 'wbx'

      attr_reader :path, :text

      def initialize(project, file)
        @repository = project.repository
        @path = File.realpath(project.path(file))
        raise Kept, "it is a link to #{@path}" unless @path.start_with?("#{File.realpath(project.root)}/")

        @bytes = File.binread(@path)
        @text = @original = @bytes.delete_prefix(BOM)
      end

      # The syntax tree and the tokens that Ruby's own parser makes of it; no tree if it does not parse.
      def tree = @tree ||= Ripper.sexp(utf8)
      def tokens = @tokens ||= Ripper.lex(utf8)
      def parses? = !tree.nil?

      # Whether it has changes that git does not have.
      def uncommitted? = ![nil, @original.lines(chomp: true)].include?(@repository.committed(@path))

      # Ripper's [line, column], which counts bytes.
      def offset((line, column)) = line_starts.fetch(line - 1) + column
      def line_start(offset) = offset.zero? ? 0 : (@text.rindex("\n", offset - 1) || -1) + 1
      def line_end(offset) = (@text.index("\n", offset) || (@text.size - 1)) + 1
      def eol = @text[/\r?\n/] || "\n"

      # The quotation mark that most of the file's strings begin with.
      def quote = @text.count('"') > @text.count("'") ? '"' : "'"

      def replace(from, to, with)
        @text = @text[0...from] + with.b + @text[to..]
        @tree = @tokens = @line_starts = nil
      end

      def substitute(pattern, with) = replace(0, @text.size, @text.gsub(pattern, with))

      # Of two empty lines that would meet, one goes too.
      def remove_line(number)
        lines = @text.lines
        gap = number > 1 && [lines[number - 2], lines[number]].all? { |line| line&.strip&.empty? }
        lines.slice!(number - 1, gap ? 2 : 1)
        replace(0, @text.size, lines.join)
      end

      # Makes these the first lines of code, in this order, wherever else the file may have them.
      def require_first(features)
        features.each { |feature| @text = @text.gsub(Regexp.new(format(PLAIN_REQUIRE.source, feature)), '') }
        place = first_line_of_code
        lines = features.map { |feature| "require #{quote}#{feature}#{quote}#{eol}" }.join
        lines += eol unless @text[place..].match?(/\A(?:require(?:_relative)?\b|\r?\n|\z)/)
        replace(place, place, lines)
      end

      # In one step, so that nobody finds half a file.
      def save
        raise Kept, 'Ruby cannot parse it' unless parses?
        raise Kept, "git does not have this line of it yet, commit it first: #{unsaved_line.strip}" if unsaved_line
        raise Kept, 'it is write-protected' unless File.writable?(@path)

        stat = File.stat(@path)
        temporary = "#{@path}.#{Process.pid}.tmp"
        File.open(temporary, NEW_FILE, 0o600) { |file| file.write(@bytes.start_with?(BOM) ? BOM : '', @text) }
        keep_owner(stat, temporary)
        File.chmod(stat.mode & 0o7777, temporary)
        File.rename(temporary, @path)
      ensure
        File.delete(temporary) if temporary && File.exist?(temporary)
      end

      private

      def utf8 = @text.dup.force_encoding(Encoding::UTF_8)

      def line_starts
        @line_starts ||= @text.each_line.inject([0]) { |starts, line| starts << (starts.last + line.bytesize) }
      end

      # Below the magic comments, and the empty line that may follow them.
      def first_line_of_code
        head = @text.each_line.take_while { |line| line.match?(MAGIC) }.sum(&:bytesize)
        head.zero? ? 0 : head + @text[head..][/\A(?:[ \t]*\r?\n)*/].bytesize
      end

      # One that the edit takes away, and that git could not bring back.
      def unsaved_line
        committed = @repository.committed(@path)
        return unless committed

        left = [*@text.lines(chomp: true), *committed].tally
        lines = @original.lines(chomp: true).reject { |line| line.strip.empty? }
        lines.tally.find { |line, count| left.fetch(line, 0) < count }&.first
      end

      # root may edit a file of somebody else's, in a container for example.
      def keep_owner(stat, file)
        File.chown(stat.uid, stat.gid, file)
      rescue Errno::EPERM
        nil # a group of the file that we are not in
      end
    end
  end
end
