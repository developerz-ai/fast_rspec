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
        @items = (@before.keys | @after.keys).filter_map { |name| judge(name) }
      end

      def packet
        unannounced = @items.each_index.select { |index| @items[index].unannounced }
        Packet.dump(@items.map(&:result), unannounced)
      end

      def failed? = @items.any?(&:failed?)

      # One line on the first failure that did not come back, if any.
      def cleared
        still = @items.select(&:failed?).map { |item| item.result.name }
        item = @before.each_value.find { |other| other.failed? && !still.include?(other.result.name) }
        describe(item.result) if item
      end

      private

      def describe(result)
        error = result.failure.error
        kind = "#{error.class.name}: " unless error.is_a?(::Minitest::Assertion)
        file = result.source_location.first.delete_prefix("#{Dir.pwd}/")
        Runner::Aftermath.line("#{result.name} in #{file}, #{kind}#{error.message}")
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
