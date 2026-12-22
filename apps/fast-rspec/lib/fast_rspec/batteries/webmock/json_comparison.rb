# frozen_string_literal: true

module WebMock
  # Finds the differences between two parsed JSON documents, a request's and a stub's. The stub's
  # may hold Regexps; no other matcher is asked, as a failure message must not run a test's code.
  class JsonComparison
    # Array elements this alike are the same element, edited; anything less is another element.
    SIMILARITY = 0.8
    # Pairing the elements of two arrays compares each with each.
    MAX_COMPARISONS = 10_000

    def initialize(exact: false)
      @exact = exact
    end

    def changes(before, after, path = '')
      # Or lists of lists that are all alike would be compared each with each, on every level.
      return [] if before.eql?(after)

      if before.is_a?(Hash) && after.is_a?(Hash) then hash_changes(before, after, path)
      elsif before.is_a?(Array) && after.is_a?(Array) then array_changes(before, after, path)
      elsif same?(before, after) then []
      else [['~', path, before, after]]
      end
    end

    def same?(actual, expected)
      return expected.match?(actual) if expected.is_a?(Regexp) && actual.is_a?(String)

      @exact ? expected.eql?(actual) : expected.equal?(actual) || (literal?(expected) && expected == actual)
    rescue ArgumentError, EncodingError # bytes that are no text
      false
    end

    # The keys only the request has, those both have and those only the stub has, each sorted.
    def split_keys(before, after)
      removed, common = before.keys.sort_by(&:to_s).partition { |key| !after.key?(key) }
      [removed, common, (after.keys - common).sort_by(&:to_s)]
    end

    # Longest common subsequence of similar elements, as [index in before, index in after]; nil when
    # there are too many to compare.
    def paired_indexes(before, after)
      return if before.size * after.size > MAX_COMPARISONS

      alike = Hash.new { |cache, (i, j)| cache[[i, j]] = similar?(before[i], after[j]) }
      lengths = [Array.new(after.size + 1, 0)]
      (before.size - 1).downto(0) do |i|
        lengths.unshift(longest_from(i, lengths.first, alike))
      end
      walk(lengths, alike)
    end

    private

    # Asking anything else whether it is equal might run a matcher.
    def literal?(value)
      case value
      when String, Numeric, Symbol, true, false, nil then true
      else false
      end
    end

    def hash_changes(before, after, path)
      removed, common, added = split_keys(before, after)
      removed.map { |key| ['-', join(path, key), before[key]] } +
        common.flat_map { |key| changes(before[key], after[key], join(path, key)) } +
        added.map { |key| ['+', join(path, key), after[key]] }
    end

    def join(path, key) = path.empty? ? key.to_s : "#{path}.#{key}"

    def array_changes(before, after, path)
      pairs = paired_indexes(before, after)
      return [['~', path, before, after]] unless pairs

      changes = pairs.flat_map { |old, new| changes(before[old], after[new], "#{path}[#{old}]") }
      from = to = 0
      [*pairs, [before.size, after.size]].each do |old, new|
        (from...old).reverse_each { |index| changes << ['-', "#{path}[#{to + index - from}]", before[index]] }
        (to...new).each { |index| changes << ['+', "#{path}[#{index}]", after[index]] }
        from = old + 1
        to = new + 1
      end
      changes
    end

    # One row of the table: the longest pairing of before[index..] with each after[j..].
    def longest_from(index, below, alike)
      (below.size - 2).downto(0).with_object([0]) do |j, row|
        row.unshift(alike[[index, j]] ? below[j + 1] + 1 : [below[j], row.first].max)
      end
    end

    def walk(lengths, alike)
      pairs = []
      i = j = 0
      while lengths[i][j].positive?
        if alike[[i, j]]
          pairs << [i, j]
          i += 1
          j += 1
        elsif lengths[i + 1][j] >= lengths[i][j + 1]
          i += 1
        else
          j += 1
        end
      end
      pairs
    end

    def similar?(before, after)
      return same?(before, after) unless [before, after].any? { |value| value.is_a?(Hash) || value.is_a?(Array) }

      total = leaves(before) + leaves(after)
      return true if total.zero?

      changed = changes(before, after).sum { |_, _, *values| values.sum { |value| leaves(value) } }
      1 - (changed / total.to_f) >= SIMILARITY
    end

    def leaves(value)
      case value
      when nil, false then 0
      when Hash then value.each_value.sum { |nested| leaves(nested) }
      when Array then value.sum { |nested| leaves(nested) }
      else 1
      end
    end
  end
end
