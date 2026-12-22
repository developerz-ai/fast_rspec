# frozen_string_literal: true

module RSpec
  module Core
    # Writes rows as a table people can read and edit:
    #
    #   example_id           | status | run_time     |
    #   -------------------- | ------ | ------------ |
    #   ./spec/a_spec.rb[1:1] | passed | 0.02 seconds |
    class ExampleStatusDumper
      def self.dump(examples)
        new(examples).dump
      end

      def initialize(examples)
        @examples = examples
      end

      def dump
        return if @examples.empty?

        headers = @examples.first.keys
        rows = [headers.map(&:to_s), *@examples.map { |example| example.values_at(*headers) }]
        widths = rows.transpose.map { |column| column.map(&:length).max }
        rows.insert(1, widths.map { |width| '-' * width })
        rows.map { |row| "#{row.zip(widths).map { |value, width| value.ljust(width) }.join(' | ')} |\n" }.join
      end
    end

    # Reads the table back into rows.
    class ExampleStatusParser
      def self.parse(string)
        new(string).parse
      end

      def initialize(string)
        @header, _divider, *@rows = string.lines
      end

      def parse
        return [] if @rows.empty?

        headers = split(@header).grep(/\S/).map(&:to_sym)
        @rows.map { |row| headers.zip(split(row)).to_h }
      end

      private

      # Values may be empty, so exactly one separator is consumed at a time.
      def split(line) = line.split(/\s+\|\s+?/, -1)
    end
  end
end
