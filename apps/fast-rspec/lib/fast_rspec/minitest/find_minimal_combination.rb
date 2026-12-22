# frozen_string_literal: true

module Minitest
  # Finds the smallest part of a list for which a test holds, by trying ever finer slices and,
  # when no single slice will do, combinations of them.
  class MinimalCombination
    # Failed samples up to this size also rule out their own halves, quarters, …
    MAX_SUBDIVIDED = 128

    def initialize(items, &test)
      @items = items
      @test = test
      @failed = {}
    end

    def find
      level = combined = 1
      loop do
        size = 2**Math.log2(@items.size).round
        slices = [2**level, size].min
        finest = slices == size

        if (hit = search(size / slices, combined))
          @items = hit
          return hit if finest

          level = combined = 1
        elsif finest
          combined += 1
          return @items if combined > size
        else
          combined = level += 1
        end
      end
    end

    private

    def search(slice_size, combined)
      @items.each_slice(slice_size).to_a.combination(combined) do |slices|
        sample = slices.flatten(1)
        next if @failed[sample]
        return sample if @test.call(sample)

        rule_out(sample)
      end
      nil
    end

    def rule_out(sample)
      @failed[sample] = true
      return if sample.size > MAX_SUBDIVIDED

      parts = 2
      while parts < sample.size
        sample.each_slice(sample.size / parts) { |part| @failed[part] = true }
        parts *= 2
      end
    end
  end
end

class Array # rubocop:disable Style/OneClassPerFile -- upstream's API is a method on Array
  def find_minimal_combination(&) = Minitest::MinimalCombination.new(self, &).find

  # Returns [combination, number of samples tried].
  def find_minimal_combination_and_count
    count = 0
    found = find_minimal_combination do |sample|
      count += 1
      yield sample
    end
    [found, count]
  end
end
