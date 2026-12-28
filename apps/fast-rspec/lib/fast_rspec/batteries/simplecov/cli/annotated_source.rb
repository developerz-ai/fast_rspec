# frozen_string_literal: true

module SimpleCov
  module CLI
    # Source lines behind their number and how often they ran, with a line below each where something never did.
    class AnnotatedSource
      def initialize(entry, source)
        @source = source
        @hits = entry.hits(:line).to_h
        @markers = entry.markers
        @number_width = source.size.to_s.size
        @hits_width = (@hits.values.max || 0).to_s.size
      end

      def lines(color:)
        @source.each.with_index(1).flat_map do |text, number|
          line = "#{number.to_s.rjust(@number_width)}  #{count(@hits[number], color)}  #{text}".rstrip
          [line, *marker(@markers[number], color)]
        end
      end

      private

      def count(hits, color)
        text = hits.to_s.rjust(@hits_width)
        return text unless hits

        Color.colorize(text, hits.zero? ? :red : :green, enabled: color)
      end

      def marker(labels, color)
        return unless labels

        "#{' ' * (@number_width + @hits_width + 4)}#{Color.colorize("^ #{labels.join(', ')}", :red, enabled: color)}"
      end
    end
  end
end
