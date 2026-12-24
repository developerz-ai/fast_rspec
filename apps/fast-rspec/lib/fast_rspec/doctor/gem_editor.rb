# frozen_string_literal: true

module FastRspec
  class Doctor
    # Edits the lines of a Gemfile or a gemspec that name gems, so that it looks as if somebody had done it by hand.
    class GemEditor
      # A comment that is not about the line below it.
      APART = %r{\A\s*#\s*(?:rubocop:|gem\b|guide at: https://bundler\.io/)}
      # The start of a line with a gem: what is called, and the bracket.
      CALL = /\A([^'"(\s]+)(\()?/

      def initialize(source, call)
        @source = source
        @call = call
      end

      # What the text has now.
      def here = GemLines.new(@source, @call)

      # Takes out the lines of a gem, with the comment that is about nothing else and with a block that is empty then.
      def remove(gem)
        while (line = here.named(gem).last)
          cut(line.from, line.to)
          remove_empty(line.parent)
        end
      end

      def unrequire(gem)
        here.named(gem).reverse_each do |line|
          text = text_of(line)
          place = text[CALL, 2] ? line.to - 1 : line.to
          @source.replace(place, place, text.match?(/:\w+\s*=>/) ? ', :require => false' : ', require: false')
        end
      end

      # Adds a line to these groups: in place of the gem that comes first in `near`, or else below the last one there.
      def add(gem, version: nil, unrequired: false, groups: [], near: [])
        words = [gem, version].compact.map { |word| "#{quote}#{word}#{quote}" }
        words = [*words, *('require: false' if unrequired)].join(', ')
        lines = here.in(groups).select { |line| whole_lines?(line.from, line.to) }
        old = lines.select { |line| near.include?(line.gem) }.min_by { |line| near.index(line.gem) }
        if old then add_in_place(old, gem, words, near)
        elsif lines.any? then add_beside(lines.last, gem, words)
        else add_apart("#{@call} #{words}", groups)
        end
      end

      private

      def text = @source.text
      def text_of(line) = text[line.from...line.to]
      def quote = here.lines.map { |line| text_of(line)[/['"]/] }.tally.max_by(&:last)&.first || @source.quote

      # Goes on with the blocks around it, from the inside out. The text above them is as it was.
      def remove_empty(block)
        while block
          _, to = here.inside(block)
          return unless to

          cut(block.from, to)
          block = block.parent
        end
      end

      def cut(from, to)
        ended = text.end_with?("\n")
        from, to = whole_lines?(from, to) ? with_surroundings(from, to) : with_semicolon(from, to)
        @source.replace(from, to, '')
        @source.replace(text.size - text[/\r?\n?\z/].size, text.size, '') if !ended && text.end_with?("\n")
      end

      # Whether there is nothing else on the lines from here to there.
      def whole_lines?(from, to)
        text[@source.line_start(from)...from].strip.empty? &&
          text[to...@source.line_end(to)].match?(/\A[ \t]*;?[ \t]*(?:#.*)?\r?\n?\z/)
      end

      def with_semicolon(from, to)
        after = text[to..][/\A[ \t]*;[ \t]*/]
        return [from, to + after.size] if after

        [from - text[0...from][/(?:[ \t]*;[ \t]*)?\z/].size, to]
      end

      def with_surroundings(from, to)
        from = @source.line_start(from)
        to = @source.line_end(to)
        from = heading(from) if text[to..].match?(/\A[ \t]*(?:\r?\n|#|end\b|\}|\z)/)
        with_empty_line(from, to)
      end

      # Where the comment above begins that heads this line and no other.
      def heading(from)
        until from.zero?
          above = @source.line_start(from - 1)
          line = text[above...from]
          break if !line.match?(/\A\s*#/) || line.match?(APART) || line.match?(Source::MAGIC)

          from = above
        end
        from
      end

      # Of two empty lines that would meet, or one that would begin or end a block, one goes too.
      def with_empty_line(from, to)
        above = from.zero? ? '' : text[@source.line_start(from - 1)...from]
        below = text[to...@source.line_end(to)]
        if below.match?(/\A\s+\z/) && above.match?(/\A\s*\z|(?:\bdo|[{|])\s*(?:#.*)?\z/)
          to = @source.line_end(to)
        elsif above.match?(/\A\s+\z/) && below.match?(/\A(?:\z|\s*(?:end\b|\}))/)
          from = @source.line_start(from - 1)
        end
        [from, to]
      end

      # A comment that is only about lines which are to go is not about the new one.
      def add_in_place(line, gem, words, leaving)
        run = run_of(line)
        start = @source.line_start(run.first.from)
        top = heading(start)
        if top < start && run.all? { |other| leaving.include?(other.gem) }
          insert(top, "#{indentation(line)}#{written_like(line, words)}#{@source.eol}")
        else
          add_beside(line, gem, words, above: true)
        end
      end

      # Lines in alphabetical order stay so.
      def add_beside(line, gem, words, above: false)
        run = run_of(line)
        follower = sorted?(run) ? run.find { |other| other.gem.downcase > gem } : (line if above)
        follower ? insert_above(follower, words) : insert_below(run.last, words)
      end

      def sorted?(lines)
        names = lines.map { |line| line.gem.downcase }
        names.size > 1 && names == names.sort
      end

      # The lines with gems that follow each other without anything in between.
      def run_of(line)
        all = here.lines.select { |other| other.parent&.from == line.parent&.from }
        all.slice_when { |one, other| @source.line_end(one.to) != @source.line_start(other.from) }
           .find { |run| run.any? { |other| other.from == line.from } }
      end

      def insert_above(line, words)
        place = @source.line_start(line.from)
        insert(place, "#{indentation(line)}#{written_like(line, words)}")
      end

      # A line under a comment of its own is no list to go on with.
      def insert_below(line, words)
        start = @source.line_start(line.from)
        headed = start.positive? && text[@source.line_start(start - 1)...start].match?(/\A\s*#/)
        insert(@source.line_end(line.to), "#{@source.eol if headed}#{indentation(line)}#{written_like(line, words)}")
      end

      # A new block at the end, unless there is one without a line that names a gem.
      def add_apart(line, groups)
        block = here.blocks.find { |other| other.for?(groups) }
        if block
          insert(@source.line_end(here.inside(block).first), "#{indentation(block)}  #{line}")
        elsif groups == [:default]
          insert(text.size, line)
        else
          eol = @source.eol
          gap = eol unless text.empty? || text.match?(/\n[ \t]*\r?\n\z/)
          insert(text.size, "#{gap}group #{groups.map(&:inspect).join(', ')} do#{eol}  #{line}#{eol}end")
        end
      end

      def written_like(line, words)
        call, bracket = text_of(line).match(CALL).captures
        bracket ? "#{call}(#{words})" : "#{call} #{words}"
      end

      def indentation(line) = text[@source.line_start(line.from)...line.from]

      # A file without an end of line at its end is to stay one.
      def insert(place, written)
        open_end = place == text.size && !text.empty? && !text.end_with?("\n")
        @source.replace(place, place, open_end ? "#{@source.eol}#{written}" : "#{written}#{@source.eol}")
      end
    end
  end
end
