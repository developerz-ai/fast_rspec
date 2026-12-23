# frozen_string_literal: true

module WebMock
  # The longest common subsequence of two lists, `rows` and `columns` long, of whose elements the block
  # says whether two are alike.
  #
  # E. W. Myers, "An O(ND) Difference Algorithm and Its Variations" (1986): it looks how far one gets
  # when no element is left out, or one, two, …, so there is little to compare in lists that are nearly
  # the same. A diagonal is where row - column is the same.
  class CommonSubsequence
    def initialize(rows, columns)
      @rows = rows
      @columns = columns
      @alike = Hash.new { |known, place| known[place] = yield(*place.divmod(columns)) }
    end

    # As [row, column]. Of several that are as long hashdiff takes the one that this finds from the end:
    # what is alike is paired, and else the row is left out if that is no worse than the column.
    def pairs
      reached = furthest_rows
      row = @rows
      column = @columns
      pairs = []
      while row.positive? && column.positive?
        if alike?(row - 1, column - 1) then pairs.unshift([row -= 1, column -= 1])
        else
          reached.pop
          reached.last.fetch(row - column - 1, -1) >= row - 1 ? row -= 1 : column -= 1
        end
      end
      pairs
    end

    private

    def alike?(row, column) = @alike[(row * @columns) + column]

    # For each number of elements left out, until one gets to the end: { diagonal => row }.
    def furthest_rows
      furthest = Hash.new(-1)
      lowest = -@columns
      (0..).each_with_object([]) do |left_out, reached|
        reached << {}
        ([-left_out, lowest].max..left_out).each do |diagonal|
          next if (left_out - diagonal).odd?

          row = reached.last[diagonal] = furthest[diagonal] = furthest_row(furthest, diagonal)
          # Diagonals below one that is through all columns lead nowhere, nor do those above all rows.
          lowest = diagonal + 1 if row - diagonal == @columns
          break if row == @rows
        end
        return reached if furthest[@rows - @columns] == @rows
      end
    end

    # One more element left out than on the diagonals beside it, then all that is alike.
    def furthest_row(furthest, diagonal)
      row = [furthest[diagonal - 1] + 1, furthest[diagonal + 1]].max
      row += 1 while row < @rows && row - diagonal < @columns && alike?(row, row - diagonal)
      row
    end
  end
end
