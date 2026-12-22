# frozen_string_literal: true

require 'json'

module WebMock
  # What to change in a JSON request body to get the stub's: ['-', path, value], ['+', path, value]
  # and ['~', path, request value, stub value].
  class RequestBodyDiff
    # Array elements this alike are the same element, edited; anything less is another element.
    SIMILARITY = 0.8

    def initialize(request_signature, request_stub)
      @request_signature = request_signature
      @request_stub = request_stub
    end

    def body_diff
      return {} unless @request_signature.json_headers?

      actual = parse(@request_signature.body)
      expected = stub_body
      actual.nil? || expected.nil? ? {} : diff('', actual, expected)
    end

    private

    def stub_body
      body = @request_stub.request_pattern&.body_pattern&.pattern
      body.is_a?(Hash) ? body : parse(body)
    end

    def parse(body)
      ::JSON.parse(body) if body.is_a?(String)
    rescue ::JSON::ParserError
      nil
    end

    def diff(path, before, after)
      if before.is_a?(Hash) && after.is_a?(Hash) then diff_hashes(path, before, after)
      elsif before.is_a?(Array) && after.is_a?(Array) then diff_arrays(path, before, after)
      elsif before == after then []
      else [['~', path, before, after]]
      end
    end

    def diff_hashes(path, before, after)
      removed, common = before.keys.sort_by(&:to_s).partition { |key| !after.key?(key) }
      added = (after.keys - common).sort_by(&:to_s)
      removed.map { |key| ['-', join(path, key), before[key]] } +
        common.flat_map { |key| diff(join(path, key), before[key], after[key]) } +
        added.map { |key| ['+', join(path, key), after[key]] }
    end

    def join(path, key) = path.empty? ? key.to_s : "#{path}.#{key}"

    def diff_arrays(path, before, after)
      pairs = paired_indexes(before, after)
      changes = pairs.flat_map { |old, new| diff("#{path}[#{old}]", before[old], after[new]) }
      from = to = 0
      [*pairs, [before.size, after.size]].each do |old, new|
        (from...old).reverse_each { |index| changes << ['-', "#{path}[#{to + index - from}]", before[index]] }
        (to...new).each { |index| changes << ['+', "#{path}[#{index}]", after[index]] }
        from = old + 1
        to = new + 1
      end
      changes
    end

    # Longest common subsequence of similar elements, as [index in before, index in after].
    def paired_indexes(before, after)
      alike = Hash.new { |cache, (i, j)| cache[[i, j]] = similar?(before[i], after[j]) }
      lengths = [Array.new(after.size + 1, 0)]
      (before.size - 1).downto(0) do |i|
        lengths.unshift(longest_from(i, lengths.first, alike))
      end
      walk(lengths, alike)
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
      return before == after unless [before, after].any? { |value| value.is_a?(Hash) || value.is_a?(Array) }

      total = leaves(before) + leaves(after)
      return true if total.zero?

      changed = diff('', before, after).sum { |_, _, *values| values.sum { |value| leaves(value) } }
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
