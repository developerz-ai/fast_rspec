# frozen_string_literal: true

module SimpleCov
  module CLI
    # Line numbers, in order, by what follows on each other: 1, 2, 3 and 5 are 1-3 and 5.
    module Ranges
      module_function

      def of(lines) = lines.slice_when { |line, following| following > line + 1 }.map { |run| run.first..run.last }

      def text(lines, separator = ',')
        of(lines).map { |range| range.one? ? range.first : "#{range.first}-#{range.last}" }.join(separator)
      end
    end
  end
end
