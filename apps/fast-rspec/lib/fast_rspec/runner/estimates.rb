# frozen_string_literal: true

module FastRspec
  module Runner
    # How long tests will take, going by the runtime log.
    class Estimates
      # `groups` are those of this run. What the log knows about some of them is what a test of the
      # others is expected to take.
      def initialize(log, groups)
        @log = log
        known = groups.uniq { |group| [group.file, group.name] }.filter_map { |group| log[group] }
        tests = known.sum(&:tests)
        @per_test = known.sum(&:seconds) / tests if tests.positive?
      end

      # Without any measurement `seconds` counts tests.
      def measured? = !@per_test.nil?

      def known?(group) = !@log[group].nil?

      # Of `count` tests of the group. The block returns their names, should it matter which.
      def seconds(group, count)
        entry = @log[group]
        return count * (@per_test || 1.0) unless entry
        return count * entry.average if entry.slow.empty? || count == entry.tests

        yield.sum(&costs(group))
      end

      # Cuts a list of tests, in their order, where a part would take longer than `limit`. Returns
      # ranges of positions. A test that alone takes longer is a part by itself.
      def cut(group, names, limit)
        first = 0
        sum = 0.0
        ranges = []
        names.map(&costs(group)).each_with_index do |cost, index|
          if index > first && sum + cost > limit
            ranges << (first..(index - 1))
            first = index
            sum = 0.0
          end
          sum += cost
        end
        ranges << (first..(names.size - 1))
      end

      private

      # What a test of the group takes, by its name.
      def costs(group)
        entry = @log[group]
        return ->(_name) { @per_test || 1.0 } unless entry

        usual = entry.usual
        ->(name) { entry.slow.fetch(name, usual) }
      end
    end
  end
end
