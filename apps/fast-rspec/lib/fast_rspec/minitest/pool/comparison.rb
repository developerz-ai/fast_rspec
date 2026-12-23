# frozen_string_literal: true

require_relative 'packet'

module FastRspec
  module MinitestPool
    # Two runs of a unit: the first beside others and with a failure, the second alone and perhaps
    # without some tests that had passed. A test has failed if it did so both times. One that passed at
    # first may fail now over what it has left behind itself, a file say.
    class Comparison
      # A result, and whether it comes without a prerecord.
      Item = Struct.new(:result, :unannounced) do
        def failed? = !result.passed? && !result.skipped?
      end

      def initialize(unit, first, second)
        @unit = unit
        @before = items(first)
        @after = items(second)
        @items = (@before.keys | @after.keys).to_h { |name| [name, judge(name)] }.compact
      end

      def packet
        items = @items.values
        Packet.dump(items.map(&:result), items.each_index.select { |index| items[index].unannounced })
      end

      def failed? = @items.each_value.any?(&:failed?)

      # One line on the first failure that did not come back, if any.
      def cleared
        name, item = @before.find { |name, first| first.failed? && !@items[name]&.failed? }
        describe(item.result, @items[name]&.result) if item
      end

      private

      def describe(result, second)
        error = result.failure.error
        kind = "#{error.class.name}: " unless error.is_a?(::Minitest::Assertion)
        file = result.source_location.first.delete_prefix("#{Dir.pwd}/")
        skipped = ' (skipped when alone)' if second&.skipped?
        Runner::Aftermath.named("#{result.name} in #{file}#{skipped}, #{kind}", error.message)
      end

      def items(packet)
        results, unannounced = Packet.load(packet)
        results.each_with_index.to_h { |result, index| [result.name, Item.new(result, unannounced.include?(index))] }
      end

      # What failed around the class, and not in one of its tests, need not appear a second time.
      def judge(name)
        before, after = [@before, @after].map { |items| items[name] }
        return after if before.nil? || (before.failed? && (after || !@unit.names.include?(name)))

        before
      end
    end
  end
end
