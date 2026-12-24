# frozen_string_literal: true

require_relative 'packet'

module FastRspec
  module MinitestPool
    # Two runs of a unit: the first beside others and with a failure, the second alone and perhaps
    # without some tests that had passed. A test has failed if it did so both times. One that passed at
    # first may fail now over what it has left behind itself, a file say. Of a test that a class runs
    # several times, and records each time, all results are those of one run.
    class Comparison
      # A result, and whether it comes without a prerecord.
      Item = Struct.new(:result, :unannounced) do
        def failed? = !result.passed? && !result.skipped?
      end

      def initialize(unit, first, second)
        @unit = unit
        @before = items(first)
        @after = items(second)
        @items = (@before.keys | @after.keys).to_h { |name| [name, judge(name)] }
      end

      def packet
        items = @items.values.flatten(1)
        Packet.dump(items.map(&:result), items.each_index.select { |index| items[index].unannounced }, @unit.names)
      end

      def failed? = @items.each_value.any? { |items| failure(items) }

      # One line on the first failure that did not come back, if any.
      def cleared
        name, items = @before.find { |name, first| failure(first) && !failure(@items[name]) }
        describe(failure(items).result, @items[name]) if name
      end

      private

      def describe(result, second)
        error = result.failure.error
        kind = "#{error.class.name}: " unless error.is_a?(::Minitest::Assertion)
        file = result.source_location.first.delete_prefix("#{Dir.pwd}/")
        skipped = ' (skipped when alone)' if second.any? { |item| item.result.skipped? }
        Runner::Aftermath.named("#{result.name} in #{file}#{skipped}, #{kind}", error.message)
      end

      def failure(items) = items.find(&:failed?)

      # By the name of the test.
      def items(packet)
        results, unannounced = Packet.load(packet, @unit.names)
        items = results.each_with_index.map { |result, index| Item.new(result, unannounced.include?(index)) }
        items.group_by { |item| item.result.name }
      end

      # What failed around the class, and not in one of its tests, need not appear a second time.
      def judge(name)
        before, after = [@before, @after].map { |items| items.fetch(name, []) }
        return after if before.empty? || (failure(before) && (after.any? || !@unit.names.include?(name)))

        before
      end
    end
  end
end
