# frozen_string_literal: true

module WebMock
  # Finds the differences between two parsed JSON documents, a request's and a stub's. The stub's
  # may hold Regexps; no other matcher is asked, as a failure message must not run a test's code.
  #
  # They are those of hashdiff, which WebMock uses, as [sign, path, value] or [sign, path, value, value]:
  # '-' is what only the request has, '+' what only the stub has, '~' what the request has in place of
  # the stub's. A path is a list of keys and indexes.
  class JsonComparison
    # Array elements this alike are the same element, edited; anything less is another element.
    SIMILARITY = 0.8
    # Lists in lists are compared each with each on every level, which can take hours. So there is a limit
    # to the values looked at for all lists of the documents together. A list that it is not enough for is
    # different as a whole.
    MAX_STEPS = 100_000

    def initialize(exact: false, max_steps: MAX_STEPS)
      @exact = exact
      @steps_left = max_steps
      @in_list = false
      @leaves = {}.compare_by_identity
    end

    def changes(before, after, path = [])
      step if @in_list
      return [] if before.eql?(after)

      if before.is_a?(Hash) && after.is_a?(Hash) then hash_changes(before, after, path)
      elsif before.is_a?(Array) && after.is_a?(Array)
        @in_list ? array_changes(before, after, path) : outermost_array_changes(before, after, path)
      elsif same?(before, after) then []
      else [['~', path, before, after]]
      end
    end

    # Of values without a Regexp or any other matcher.
    def equal_json?(actual, expected) = @exact ? actual.eql?(expected) : actual == expected

    # null, false and lists of nothing else do not count, so any two of them are similar.
    def blank?(value) = leaves(value).zero?

    private

    def step
      throw :too_many_steps if (@steps_left -= 1).negative?
    end

    def same?(actual, expected)
      return expected.match?(actual) if expected.is_a?(Regexp) && actual.is_a?(String)

      @exact ? expected.eql?(actual) : expected.equal?(actual) || (literal?(expected) && expected == actual)
    rescue ArgumentError, EncodingError # bytes that are no text
      false
    end

    # Asking anything else whether it is equal might run a matcher.
    def literal?(value)
      case value
      when String, Numeric, Symbol, true, false, nil then true
      else false
      end
    end

    def hash_changes(before, after, path)
      removed, common = before.keys.sort_by(&:to_s).partition { |key| !after.key?(key) }
      added = (after.keys - common).sort_by(&:to_s)
      removed.map { |key| ['-', [*path, key], before[key]] } +
        common.flat_map { |key| changes(before[key], after[key], [*path, key]) } +
        added.map { |key| ['+', [*path, key], after[key]] }
    end

    def outermost_array_changes(before, after, path)
      @in_list = true
      catch(:too_many_steps) { return array_changes(before, after, path) }
      [['~', path, before, after]]
    ensure
      @in_list = false
    end

    def array_changes(before, after, path)
      pairs = CommonSubsequence.new(before.size, after.size) { |old, new| similar?(before[old], after[new]) }.pairs
      pairs.flat_map { |old, new| changes(before[old], after[new], [*path, old]) } +
        replaced(edits(before, after, pairs)).map { |sign, index, *values| [sign, [*path, index], *values] }
    end

    # What is between two pairs is taken out of `before`, last element first, and put in from `after`.
    # An index is the one it has then.
    def edits(before, after, pairs)
      from = to = 0
      [*pairs, [before.size, after.size]].flat_map do |old, new|
        removed = (from...old).map { |index| ['-', to + index - from, before[index]] }
        added = (to...new).map { |index| ['+', index, after[index]] }
        from = old + 1
        to = new + 1
        removed.reverse + added
      end
    end

    # One element out and one in at the same index is one change.
    def replaced(edits)
      removed, added = %w[- +].map do |sign|
        edits.filter_map { |edit| edit.drop(1) if edit.first == sign }.to_h
      end
      edits.filter_map do |sign, index, value|
        if sign == '+' then [sign, index, value] unless removed.key?(index)
        else added.key?(index) ? ['~', index, value, added[index]] : [sign, index, value]
        end
      end
    end

    def similar?(before, after)
      return true if blank?(before) && blank?(after)

      total = leaves(before) + leaves(after)
      changed = changes(before, after).sum { |_, _, *values| values.sum { |value| leaves(value) } }
      1 - (changed / total.to_f) >= SIMILARITY
    end

    def leaves(value)
      case value
      when nil, false then 0
      when Hash then @leaves[value] ||= value.each_value.sum { |nested| leaves(nested) }
      when Array then @leaves[value] ||= value.sum { |nested| leaves(nested) }
      else 1
      end
    end
  end
end
