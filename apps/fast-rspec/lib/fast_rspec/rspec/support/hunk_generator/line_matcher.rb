# frozen_string_literal: true

module RSpec
  module Support
    class HunkGenerator
      # Longest common subsequence of two lists of lines (Hunt–Szymanski). When several are
      # equally long, picks the one diff-lcs picks, so our diffs read like upstream's.
      class LineMatcher
        Link = Struct.new(:previous, :old_index, :new_index)
        NONE = [].freeze
        private_constant :Link, :NONE

        def initialize(old_lines, new_lines)
          @old = old_lines
          @new = new_lines
        end

        # Index pairs [old, new] of the matching lines, ascending.
        def pairs
          head = common_prefix
          tail = common_suffix(head)
          Array.new(head) { |index| [index, index] } +
            middle_pairs(head...(@old.size - tail), head...(@new.size - tail)) +
            Array.new(tail) { |index| [@old.size - tail + index, @new.size - tail + index] }
        end

        private

        def shortest = [@old.size, @new.size].min

        def common_prefix
          size = 0
          size += 1 while size < shortest && @old[size] == @new[size]
          size
        end

        def common_suffix(head)
          size = 0
          size += 1 while size < shortest - head && @old[-size - 1] == @new[-size - 1]
          size
        end

        # ends[n] is the smallest new index that finishes a common subsequence of n + 1 lines;
        # chains[n] is that subsequence, linked backwards.
        def middle_pairs(old_range, new_range)
          positions = new_range.group_by { |index| @new[index] }
          ends = []
          chains = []
          old_range.each do |old_index|
            length = ends.size
            positions.fetch(@old[old_index], NONE).reverse_each do |new_index|
              length = extended_length(ends, new_index, length)
              next if ends[length] == new_index

              ends[length] = new_index
              chains[length] = Link.new(length.zero? ? nil : chains[length - 1], old_index, new_index)
            end
          end
          unlink(chains.last)
        end

        # The first index, at most `limit`, whose end is not before new_index. Usually close to
        # the previous one, so it searches from there with growing steps, then bisects.
        def extended_length(ends, new_index, limit)
          step = 1
          low = limit - 1
          while low >= 0 && ends[low] >= new_index
            limit = low
            low -= step
            step *= 2
          end
          low = -1 if low.negative?
          while limit - low > 1
            middle = (low + limit) / 2
            ends[middle] >= new_index ? limit = middle : low = middle
          end
          limit
        end

        def unlink(link)
          pairs = []
          while link
            pairs << [link.old_index, link.new_index]
            link = link.previous
          end
          pairs.reverse
        end
      end
    end
  end
end
