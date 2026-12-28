# frozen_string_literal: true

module SimpleCov
  module CLI
    # What a report has on one file. Other tools write such reports too: what is not as it should be is not there.
    class Entry
      def initialize(data)
        @data = data.is_a?(Hash) ? data : {}
      end

      def lines = list('lines')

      def percent(criterion) = @data["#{CRITERIA.fetch(criterion)}_covered_percent"]
      def covered(criterion) = @data["covered_#{CRITERIA.fetch(criterion)}"].to_i
      def total(criterion) = @data["total_#{CRITERIA.fetch(criterion)}"].to_i

      # [line, how often it ran] of every line, branch or method that counts.
      def hits(criterion)
        items = list(CRITERIA.fetch(criterion)) || []
        pairs = criterion == :line ? items.each_with_index.map { |hits, index| [index + 1, hits] } : regions(items)
        pairs.select { |line, hits| line.is_a?(Integer) && hits.is_a?(Integer) }
      end

      # The lines on which something never ran.
      def missed(criterion) = hits(criterion).filter_map { |line, hits| line if hits.zero? }.uniq.sort

      # Line => what never ran there, in words.
      def markers
        CRITERIA.each_key.with_object({}) do |criterion, markers|
          label = criterion == :line ? 'missed' : "#{criterion} missed"
          hits(criterion).each { |line, hits| (markers[line] ||= []) << label if hits.zero? }
        end
      end

      # The lines of the file, if the report has them.
      def source
        source = list('source')
        source if source&.all?(String)
      end

      private

      def list(name) = @data[name].is_a?(Array) ? @data[name] : nil

      def regions(items)
        items.grep(Hash).map { |item| [item['report_line'] || item['start_line'], item['coverage']] }
      end
    end
  end
end
