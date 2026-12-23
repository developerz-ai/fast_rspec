# frozen_string_literal: true

module FastRspec
  module Runner
    # How long tests will take, going by the runtime log.
    class Estimates
      def initialize(log)
        @log = log
        @guesses = {}
      end

      # Whether there is anything to go by. If not, `seconds` counts tests.
      def measured? = !@log.empty?

      def known?(group) = !@log[group].nil?

      # Whether nothing is known of the others in its directory either.
      def strange?(group) = !known?(group) && !@log.directories.key?(File.dirname(group.file))

      # Of `count` tests of the group. The block returns their names, should it matter which.
      def seconds(group, count)
        entry = @log[group]
        return count * guess(group) unless entry
        return count * entry.average if entry.slow.empty? || count == entry.tests

        yield.sum(&costs(group))
      end

      # Cuts a list of tests, in their order, where a part would take longer than `limit`. Returns
      # ranges of positions. A test that alone takes longer is a part by itself.
      def cut(group, names, limit) = ranges(names.map(&costs(group)), limit)

      # The same for a list of lists, each of tests that stay together. Returns lists of tests.
      def pieces(group, chunks, limit)
        cost = costs(group)
        ranges(chunks.map { |names| names.sum(&cost) }, limit).map { |range| chunks[range].flatten(1) }
      end

      private

      def ranges(costs, limit)
        first = 0
        sum = 0.0
        ranges = []
        costs.each_with_index do |cost, index|
          if index > first && sum + cost > limit
            ranges << (first..(index - 1))
            first = index
            sum = 0.0
          end
          sum += cost
        end
        ranges << (first..(costs.size - 1))
      end

      # What a test of a new group is expected to take: as long as the others in its directory do, or else
      # in the nearest one above of which something is known. A system test says nothing about a model.
      def guess(group)
        measured? ? nearest(File.dirname(group.file)) : 1.0
      end

      def nearest(directory)
        @guesses[directory] ||= begin
          known = @log.directories
          parent = File.dirname(directory)
          # Above a file outside of the project may be nothing that is known, and then all there is counts.
          seconds, tests = known[directory] || (known.values.max_by(&:last) if parent == directory)
          if tests&.positive?
            seconds / tests
          else
            parent == directory ? 1.0 : nearest(parent)
          end
        end
      end

      # What a test of the group takes, by its name.
      def costs(group)
        entry = @log[group]
        unless entry
          guess = guess(group)
          return ->(_name) { guess }
        end

        usual = entry.usual
        ->(name) { entry.slow.fetch(name, usual) }
      end
    end
  end
end
