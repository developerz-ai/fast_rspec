# frozen_string_literal: true

module Minitest
  # Folds repeated runs of lines, so a SystemStackError's thousands of frames fit on a screen:
  #
  #    +->> 67 cycles of 4 lines:
  #    | …
  #    +-<<
  module Compress
    PASSES = 3
    WINDOWS_PER_LINE = 5
    MAX_WINDOWS = 100

    def compress(lines)
      folded = lines
      PASSES.times do
        best = foldings(folded).min_by { |blocks| blocks.flatten.size }
        break unless best

        folded = best.flat_map { |count, block| count > 1 ? [[count, compress(block)]] : block }
      end
      unfold(folded)
    end

    private

    # Every way of cutting the lines into equal blocks that makes neighbours repeat.
    def foldings(lines)
      repeating_windows(lines).filter_map do |offset, size|
        blocks = [lines.take(offset), *lines.drop(offset).each_slice(size)].reject(&:empty?)
        runs = blocks.chunk_while { |a, b| a == b }.map { |run| [run.size, run.first] }
        runs if runs.any? { |count, _block| count > 1 }
      end
    end

    # [offset, size] guesses: the distance between two sightings of a line is a likely period.
    # Lines seen over the longest stretch are the most promising.
    def repeating_windows(lines)
      sightings = lines.each_index.group_by { |index| lines[index] }.values.reject(&:one?)
      sightings = sightings.sort_by { |at| [at.first - at.last, at.first] }
      windows = sightings.flat_map do |at|
        at.each_cons(2).map { |from, to| [from, to - from] }
          .sort_by { |from, size| [-size, from] }.first(WINDOWS_PER_LINE)
      end
      windows.first(MAX_WINDOWS)
    end

    def unfold(lines)
      lines.flat_map do |line|
        next [line] unless line.is_a?(Array)

        count, block = line
        block = unfold(block)
        [" +->> #{count} cycles of #{block.size} lines:", *block.map { |inner| " | #{inner}" }, ' +-<<']
      end
    end
  end
end
