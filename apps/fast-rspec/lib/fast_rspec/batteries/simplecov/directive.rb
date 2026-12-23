# frozen_string_literal: true

require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  # `# simplecov:disable` and `# simplecov:enable`. On a line of its own a directive holds until its
  # opposite; behind code it holds for that line. It may name criteria (`disable branch, method`);
  # whatever else follows is a remark.
  module Directive
    autoload :Template, 'fast_rspec/batteries/simplecov/directive/template'

    CATEGORIES = %i[line branch method].freeze
    CATEGORY = /(?:#{CATEGORIES.join('|')})/
    PATTERN = /#\s*simplecov\s*:\s*(disable|enable)\b(?:\s+(#{CATEGORY}(?:\s*,\s*#{CATEGORY})*)\b)?/
    private_constant :CATEGORY, :PATTERN

    module_function

    # Criterion => ranges of the lines (from 1) left out of it.
    def disabled_ranges(lines)
      ranges = CATEGORIES.to_h { |category| [category, []] }
      opened = {}
      directives(lines) do |number, disables, categories, inline|
        categories.each do |category|
          if inline
            ranges[category] << (number..number) if disables
          elsif disables
            opened[category] ||= number
          elsif opened.key?(category)
            ranges[category] << (opened.delete(category)..number)
          end
        end
      end
      opened.each { |category, start| ranges[category] << (start..lines.size) }
      ranges
    end

    def directives(lines)
      return unless lines.any? { |line| line.include?('simplecov') }

      comments(lines) do |number, column, text|
        match = (PATTERN.match(text) if text.valid_encoding?) or next
        categories = match[2]&.split(/\s*,\s*/)&.map(&:to_sym) || CATEGORIES
        before = "#{lines[number - 1].byteslice(0, column)}#{match.pre_match}".scrub
        yield number, match[1] == 'disable', categories, !before.strip.empty?
      end
    end

    # Real ones: strings and heredocs may hold the same text.
    def comments(lines)
      require 'ripper'
      Ripper.lex(lines.map { |line| "#{line.chomp}\n" }.join).each do |(number, column), type, text|
        yield number, column, text if type == :on_comment
      end
    end
    private_class_method :directives, :comments
  end
end
