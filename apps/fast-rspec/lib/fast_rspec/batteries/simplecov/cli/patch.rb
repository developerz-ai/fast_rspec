# frozen_string_literal: true

module SimpleCov
  module CLI
    # The coverage of the lines that a change touches: whether what is new is tested.
    class Patch < Command
      private

      def define_options(parser)
        define_report_options(parser)
        parser.on('--base REF') { |ref| @base = ref }
        parser.on('--minimum N', Float) { |percent| @minimum = percent }
        parser.on('--find-renames') { @find_renames = true }
        parser.on('--annotate KIND') { |kind| @annotate = kind }
      end

      def call(arguments)
        if (extra = arguments.first)
          raise Failure, "unexpected argument #{extra.inspect} (did you mean `--base #{extra}`?)"
        end

        Annotations.check(@annotate, json: @json) if @annotate
        table = PatchTable.new(rows)
        print_table(table)
        @minimum && table.below?(@minimum) ? 1 : 0
      end

      def print_table(table)
        if @annotate then table.annotations.print(stdout, @annotate)
        elsif @json then print_json(table.as_json)
        elsif table.empty? then say('no coverable lines changed')
        else stdout.puts(table.lines(color: color?))
        end
      end

      def rows
        report.files # before git is asked
        root = Git.root
        changed_lines(root).filter_map do |path, lines|
          entry = Entry.new(entries[path] || entries[File.join(root, path)])
          lines = lines_of(entry) if lines == :all
          warn_about_age(path, entry, lines)
          row = PatchTable::Row.of(path, entry, lines)
          row if row.scored?
        end
      end

      def changed_lines(root)
        base = @base || Git.default_base
        reason = 'a ref cannot begin with "-"' if base.start_with?('-')
        reason ||= 'is this a git working tree, and does the ref exist?' unless root
        raise Git::Failed, reason if reason

        ChangedLines.new(root, base, find_renames: @find_renames).to_h
      rescue Git::Failed => e
        raise Failure, "could not run `git diff` against #{base.inspect} (#{e.message})"
      end

      # By the names in the report and by the files that these are, as git tells those without symbolic links.
      def entries
        @entries ||= report.files.each_with_object(report.files.dup) do |(name, data), entries|
          entries[File.realdirpath(name)] ||= data
        rescue SystemCallError
          next # its directory is gone
        end
      end

      def lines_of(entry) = (1..(entry.lines || []).size).to_a

      def warn_about_age(path, entry, lines)
        known = entry.lines&.size
        return unless known && lines.any? { |line| line > known }

        warn("#{path} changed beyond the #{known}-line entry in the report " \
             '(is the report stale? regenerate it and rerun)')
      end
    end
  end
end
